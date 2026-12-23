import Foundation
#if canImport(SwiftSyntax) && canImport(SwiftParser)
import SwiftSyntax
import SwiftParser
#endif

// audit-helper.swift — v5.1.0 — script auxiliaire du skill « audit-code-complet »
//
// Rôle : produire des PISTES de revue (pas des preuves) et lancer build/tests/lint
// de façon sûre, avec une sortie structurée (JSON par défaut, ou --text).
//
// Usage :
//   swift audit-helper.swift <dossier-ou-fichier.swift> [options]
//   swiftc -O audit-helper.swift -o audit-helper && ./audit-helper <chemin> [options]
//   Précis (arbre syntaxique, SwiftSyntax fourni avec la chaîne Swift, rien à télécharger) :
//     H="$(dirname "$(dirname "$(xcrun --find swiftc)")")/lib/swift/host"
//     swiftc -O audit-helper.swift -o audit-helper -I "$H" -L "$H" -lSwiftSyntax -lSwiftParser -Xlinker -rpath -Xlinker "$H"
//
// Options :
//   --tests              lance build + tests (SwiftPM, ou xcodebuild avec --scheme)
//   --scheme NOM         schéma Xcode à tester (projets sans Package.swift)
//   --sanitize KIND      thread | address | undefined (avec --tests)
//   --coverage           active la couverture de code (avec --tests)
//   --repeat N           répète l'étape de tests N fois (détection de tests instables)
//   --lint               lance swiftlint s'il est installé
//   --timeout SECONDES   délai maximal par commande (défaut 600)
//   --max-findings N     nombre maximal de constats affichés (défaut 200)
//   --text               sortie lisible au lieu du JSON
//   --sarif              sortie SARIF 2.1.0 (GitHub code scanning) au lieu du JSON
//   --config FICHIER     JSON : rules{id:{enabled,severity}}, min_severity, exclude, force_unwrap_literal_calls
//   --baseline FICHIER   masque les constats déjà connus (les « high » restent toujours affichés)
//   --baseline-write F   écrit le fichier de référence à partir d'une analyse complète
//   --strict             code de sortie 2 : constat HAUT, commande en échec, contrôle demandé non exécuté,
//                        fichier illisible ou aucun fichier analysé
//   --changed-since REF  n'analyse que les fichiers modifiés depuis REF (git) + fichiers non suivis
//   --changed-lines      avec --changed-since : écarte les constats NON critiques situés sur des lignes inchangées ; les constats high sont
//                        toujours conservés (marqués outsideChangedLines) ; les écartés sont listés à part (voir limites dans le SKILL.md)
//   --manifest FICHIER   incrémental par empreintes : saute les fichiers inchangés depuis le dernier passage
//                        (le manifeste doit être écrit HORS du projet ; il ne prouve aucune relecture)
//   --git-state          commit, branche et état git d'un dossier, sans rien exécuter de ce que le dépôt déclare
//   --sandbox            avec --tests (paquets SwiftPM) : réseau coupé, écritures limitées, secrets illisibles
//   --no-syntax          analyse par expressions régulières même si l'arbre syntaxique est disponible
//   --score REP RAPPORT  note un rapport d'audit contre les réponses d'un banc de défauts plantés
//   --semantic-map CARTE compare l'idée de l'utilisateur et le projet (format : references/boucle-amelioration.md)
//   --version            version et mode d'analyse
//   --selftest DOSSIER   vérifie les règles sur des fichiers annotés « // expect: id1, id2 » (sans auditer de projet)
//   --help               affiche cette aide
//
// Suppression d'un faux positif : ajouter « // audit:ignore » (ou « // audit:ignore <id-règle> »)
// sur la ligne concernée ou sur la ligne de commentaire juste au-dessus.
//
// Lecture seule pour git : filtres et hooks déclarés par une configuration sont neutralisés (voir gitEnvironment),
// y compris quand ce sont SwiftPM ou Xcode qui appellent git pendant les tests (voir buildEnvironment).
//
// Pour macOS uniquement.
//
// Limites : analyse heuristique (motifs sur le code débarrassé de ses commentaires et du contenu de ses
// chaînes, arbre syntaxique pour quatre règles). Faux positifs ET faux négatifs possibles.
// Un rapport vide ne prouve pas l'absence de défaut.

let toolVersion = "5.1.0"

// MARK: - Modèles

enum Severity: String, Codable {
    case high, medium, low, info

    var rank: Int {
        switch self {
        case .high: return 0
        case .medium: return 1
        case .low: return 2
        case .info: return 3
        }
    }

    var lowered: Severity {
        switch self {
        case .high: return .medium
        case .medium: return .low
        case .low, .info: return .info
        }
    }
}

enum Scope {
    case bare   // sans commentaires ni contenu des chaînes
    case code   // sans commentaires, chaînes conservées
    case raw    // ligne d'origine
}

struct Rule {
    let id: String
    let severity: Severity
    let scope: Scope
    let regex: NSRegularExpression
    let message: String
    let hint: String
    var redact = false
    var lowerInTests = false
    var wholeText = false   // appliquée au fichier entier : le motif peut s'étaler sur plusieurs lignes
    var needles: [[UInt8]] = []   // préfiltre (voir ruleNeedles) ; vide = toujours lancer l'expression
}

/// Préfiltre de performance : chaque motif EXIGE au moins une de ces chaînes (casse exacte).
/// Toute modification d'une expression doit être reportée ici, sinon des constats disparaissent ;
/// une règle absente de la table n'est simplement pas filtrée.
let ruleNeedles: [String: [String]] = [
    "force-try": ["try!"], "force-cast": ["as!"], "force-unwrap": ["!"],
    "fatal-error": ["fatalError", "preconditionFailure"], "unsafe-api": ["nsafe"], "shell-exec": ["bin/"],
    "process-launch": ["Process", "NSTask", "posix_spawn", "popen", "system"],
    "dynamic-exec": ["NSAppleScript", "dlopen", "NSExpression"], "secret-literal": ["\""],
    "known-token": ["sk-", "k_live_", "AKIA", "AIza", "github_pat_", "ghp_", "gho_", "ghu_", "ghs_", "ghr_", "xox"],
    "insecure-http": ["http://"], "tls-bypass": ["URLCredential", "NSAllowsArbitraryLoads", "disableCertificateValidation"],
    "weak-crypto": ["CC_", "Insecure.", "kCCAlgorithm"], "main-sync": ["main.sync"],
    "unchecked-concurrency": ["Sendable", "nonisolated"],
    "lifecycle-check": ["addObserver", "scheduledTimer", ".sink", "unowned"], "resource-close": ["FileHandle", "fopen"],
    "swallowed-error": ["try?"], "debug-output": ["print", "dump", "NSLog"], "division-check": ["/", "%"],
    "int-conversion": ["Int"], "path-concat": ["+"], "dateformat-week-year": ["YYYY"], "sleep-call": ["sleep"],
    "todo-marker": ["TODO", "FIXME", "HACK", "XXX"]
]

/// Recherche d'octets : bien moins coûteuse qu'une expression régulière lancée sur chaque ligne.
func containsAny(_ haystack: [UInt8], _ needles: [[UInt8]]) -> Bool {
    for needle in needles {
        guard let head = needle.first, haystack.count >= needle.count else { continue }
        for start in 0...(haystack.count - needle.count) where haystack[start] == head {
            var k = 1
            while k < needle.count && haystack[start + k] == needle[k] { k += 1 }
            if k == needle.count { return true }
        }
    }
    return false
}

struct Finding: Codable {
    let rule: String
    var severity: Severity
    let file: String
    let line: Int
    let column: Int
    let message: String
    let hint: String
    let excerpt: String
    let inTests: Bool
    var outsideChangedLines: Bool? = nil
    var contentHash: String? = nil     // empreinte de la ligne, indépendante de son numéro
    var baselineState: String? = nil   // avec --baseline : « new » ou « unchanged »
}

struct CommandResult: Codable {
    var command: String
    let exitCode: Int32
    let timedOut: Bool
    let durationSeconds: Double
    let outputTail: String
    var failureLines: [String]? = nil   // erreurs et tests en échec, où qu'ils soient dans la sortie
}

struct Report: Codable {
    let tool: String
    let root: String
    let scannedFiles: Int
    let scannedLines: Int
    let unreadableFiles: [String]
    let suppressed: Int
    let incremental: String?
    let skippedUnchanged: Int
    let totalFindings: Int
    let findingsShown: Int
    let bySeverity: [String: Int]
    let byRule: [String: Int]
    let findings: [Finding]
    let commands: [CommandResult]
    let notes: [String]
    let limitations: [String]
    var filteredFindings: [Finding]? = nil
    var filteredBySeverity: [String: Int]? = nil
    var highOutsideChangedLines: Int? = nil
    var excludedFiles: Int? = nil
    var filteredByConfig: Int? = nil
    var allowedByConfig: Int? = nil
    var baselineSuppressed: Int? = nil
    var baselineStale: Int? = nil
    var skippedPaths: [String]? = nil     // liens sortants, dossiers illisibles, fichiers spéciaux
    var suppressedHigh: [String]? = nil   // règles high masquées par « audit:ignore » (50 au plus)
}

struct Options {
    var root = ""
    var tests = false
    var lint = false
    var coverage = false
    var text = false
    var strict = false
    var sanitize: String? = nil
    var scheme: String? = nil
    var repeatCount = 1
    var timeout: Double = 600
    var maxFindings = 200
    var changedSince: String? = nil
    var changedLines = false
    var manifest: String? = nil
    var selftest: String? = nil
    var config: String? = nil
    var baseline: String? = nil
    var baselineWrite: String? = nil
    var sarif = false
    var gitState = false
    var sandbox = false
    var noSyntax = false
    var score: (answers: String, report: String)? = nil
    var semanticMap: String? = nil
}

// MARK: - Utilitaires

let usage = """
Usage : audit-helper <dossier-ou-fichier.swift> [--tests] [--scheme NOM] [--sanitize thread|address|undefined]
                     [--coverage] [--repeat N] [--lint] [--timeout S] [--max-findings N] [--text] [--strict]
                     [--changed-since REF [--changed-lines] | --manifest FICHIER]
                     [--config FICHIER] [--baseline FICHIER] [--baseline-write FICHIER] [--sarif]
                     [--sandbox] [--no-syntax]
       audit-helper <dossier> --git-state
       audit-helper --score <reponses.tsv> <rapport>
       audit-helper --semantic-map <carte.tsv>
       audit-helper --selftest <dossier-de-fixtures> [--no-syntax]
       audit-helper --version
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func rx(_ pattern: String) -> NSRegularExpression {
    do {
        return try NSRegularExpression(pattern: pattern)
    } catch {
        fail("Expression régulière invalide : \(pattern) (\(error))")
    }
}

func parseOptions(_ argv: [String]) -> Options {
    var options = Options()
    var index = 0

    func value(for flag: String) -> String {
        index += 1
        guard index < argv.count else { fail("Valeur manquante pour \(flag)") }
        return argv[index]
    }

    while index < argv.count {
        let arg = argv[index]
        switch arg {
        case "--tests": options.tests = true
        case "--lint": options.lint = true
        case "--coverage": options.coverage = true
        case "--text": options.text = true
        case "--strict": options.strict = true
        case "--scheme": options.scheme = value(for: arg)
        case "--changed-since":
            let ref = value(for: arg)
            guard !ref.hasPrefix("-") else { fail("--changed-since attend une référence git, pas une option.") }
            options.changedSince = ref
        case "--manifest": options.manifest = value(for: arg)
        case "--changed-lines": options.changedLines = true
        case "--selftest": options.selftest = value(for: arg)
        case "--config": options.config = value(for: arg)
        case "--baseline": options.baseline = value(for: arg)
        case "--baseline-write": options.baselineWrite = value(for: arg)
        case "--sarif": options.sarif = true
        case "--git-state": options.gitState = true
        case "--sandbox": options.sandbox = true
        case "--no-syntax": options.noSyntax = true
        case "--score":
            let answers = value(for: arg)
            options.score = (answers, value(for: arg))
        case "--semantic-map": options.semanticMap = value(for: arg)
        case "--version":
            print("audit-helper \(toolVersion) (analyse : \(syntaxAvailable ? "arbre syntaxique" : "expressions régulières"))")
            exit(0)
        case "--sanitize":
            let kind = value(for: arg)
            guard ["thread", "address", "undefined"].contains(kind) else {
                fail("--sanitize accepte : thread, address ou undefined")
            }
            options.sanitize = kind
        case "--repeat":
            guard let n = Int(value(for: arg)), n >= 1, n <= 20 else { fail("--repeat attend un entier entre 1 et 20") }
            options.repeatCount = n
        case "--timeout":
            guard let t = Double(value(for: arg)), t > 0, t <= 86_400 else { fail("--timeout attend un nombre de secondes entre 0 et 86400 (24 h)") }
            options.timeout = t
        case "--max-findings":
            guard let n = Int(value(for: arg)), n >= 1 else { fail("--max-findings attend un entier >= 1") }
            options.maxFindings = n
        case "--help", "-h":
            print(usage)
            exit(0)
        default:
            if arg.hasPrefix("--") { fail("Option inconnue : \(arg)\n\(usage)") }
            if options.root.isEmpty { options.root = arg } else { fail("Un seul chemin est attendu.\n\(usage)") }
        }
        index += 1
    }

    if options.root.isEmpty && options.selftest == nil && options.score == nil && options.semanticMap == nil { fail(usage) }
    if options.sandbox && !options.tests { fail("--sandbox exige --tests.") }
    if options.changedLines && options.changedSince == nil {
        fail("--changed-lines exige --changed-since REF.")
    }
    if options.changedSince != nil && options.manifest != nil {
        fail("--changed-since et --manifest sont exclusifs : choisir un seul mode incrémental.")
    }
    if options.baselineWrite != nil && (options.changedSince != nil || options.manifest != nil) {
        fail("--baseline-write exige une analyse complète (sans --changed-since ni --manifest).")
    }
    if options.sarif && options.text { fail("--sarif et --text sont incompatibles.") }
    return options
}

func trailingWord(_ text: String) -> String {
    var word = ""
    for ch in text.reversed() {
        if ch.isLetter || ch.isNumber || ch == "_" {
            word.insert(ch, at: word.startIndex)
        } else {
            break
        }
    }
    return word
}

func isTestPath(_ relativePath: String) -> Bool {
    return relativePath.contains("Tests/") || relativePath.contains("/Test/") || relativePath.hasPrefix("Test/") || relativePath.hasSuffix("Tests.swift")
}

// MARK: - Exécution de commandes (sans shell, sans interblocage, avec délai)

struct RawResult {
    let label: String
    let exitCode: Int32
    let timedOut: Bool
    let duration: Double
    let output: String
    var errorOutput = ""   // vide si stderr est fusionné dans output
}

/// Tampon rempli par un fil de lecture et lu par le fil principal. `limit` : octets de fin conservés (nil = tout).
final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let limit: Int?
    init(limit: Int?) { self.limit = limit }
    func append(_ chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        if let limit = limit, data.count > 2 * limit { data = Data(data.suffix(limit)) }
    }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}

/// Lit un tube jusqu'à sa fermeture sur un fil séparé ; le sémaphore est signalé à la fin.
func drain(_ handle: FileHandle, into buffer: OutputBuffer) -> DispatchSemaphore {
    let done = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)   // audit:ignore racy-shared-mutation (tampon protégé par verrou)
        }
        done.signal()
    }
    return done
}

/// `mergeStderr: false` sépare les deux flux : un avertissement ne doit jamais se mêler à une liste de fichiers.
func runRaw(_ executable: String, _ arguments: [String], cwd: String?, timeout: Double,
            mergeStderr: Bool = true, tailLimit: Int? = nil, environment: [String: String]? = nil) -> RawResult {
    let started = Date()
    let label = ([executable] + arguments).joined(separator: " ")

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")        // cherche l'exécutable dans le PATH
    process.arguments = [executable] + arguments
    if let environment = environment { process.environment = environment }
    if let cwd = cwd { process.currentDirectoryURL = URL(fileURLWithPath: cwd) }

    let pipe = Pipe()
    let errorPipe = mergeStderr ? pipe : Pipe()
    process.standardOutput = pipe
    process.standardError = errorPipe
    process.standardInput = FileHandle.nullDevice

    do {
        try process.run()
    } catch {
        return RawResult(label: label, exitCode: -1, timedOut: false, duration: 0,
                         output: "Impossible de lancer la commande : \(error)")
    }

    // Lecture sur des fils séparés : un pipe plein (~64 Ko) bloquerait l'enfant.
    let output = OutputBuffer(limit: tailLimit)
    let errors = OutputBuffer(limit: tailLimit)
    let outputDone = drain(pipe.fileHandleForReading, into: output)
    var outputOpen = true
    let errorsDone = mergeStderr ? nil : drain(errorPipe.fileHandleForReading, into: errors)
    var errorsOpen = !mergeStderr

    // Le délai ne dépend pas de la fermeture du tube : un petit-fils peut le garder ouvert après la mort de l'enfant.
    let deadline = started.addingTimeInterval(timeout)
    var exitedAt: Date? = nil
    var timedOut = false
    while true {
        if outputOpen && outputDone.wait(timeout: .now() + 0.02) == .success { outputOpen = false }
        if errorsOpen && errorsDone?.wait(timeout: .now()) == .success { errorsOpen = false }
        let running = process.isRunning
        if !running && !outputOpen && !errorsOpen { break }
        if !running {
            if exitedAt == nil { exitedAt = Date() }
            if let exited = exitedAt, Date().timeIntervalSince(exited) > 2 { break }
        }
        if Date() >= deadline {
            timedOut = running
            if running { killTree(process) }
            if outputOpen { _ = outputDone.wait(timeout: .now() + 2) }
            if errorsOpen { _ = errorsDone?.wait(timeout: .now() + 2) }
            break
        }
        if !outputOpen { Thread.sleep(forTimeInterval: 0.02) }   // audit:ignore sleep-call
    }
    process.waitUntilExit()

    return RawResult(label: label,
                     exitCode: process.terminationStatus,
                     timedOut: timedOut,
                     duration: Date().timeIntervalSince(started),
                     output: output.text,
                     errorOutput: errors.text)
}

/// PID de tous les descendants de `pid` (via ps) ; vide si ps est indisponible ou ne répond pas sous 3 s.
func descendants(of pid: Int32) -> [Int32] {
    let ps = Process()
    ps.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    ps.arguments = ["ps", "-A", "-o", "pid=,ppid="]
    let pipe = Pipe()
    ps.standardOutput = pipe
    ps.standardError = FileHandle.nullDevice
    ps.standardInput = FileHandle.nullDevice
    guard (try? ps.run()) != nil else { return [] }
    let listing = OutputBuffer(limit: nil)
    let finished = drain(pipe.fileHandleForReading, into: listing)
    // Pas de runRaw ici : son délai appelle killTree, donc descendants(), et un ps bloqué ferait boucler l'arrêt.
    guard finished.wait(timeout: .now() + 3) == .success else {
        _ = kill(ps.processIdentifier, SIGKILL)
        return []
    }
    ps.waitUntilExit()   // audit:ignore pipe-wait-order (le tube est lu en continu par drain)
    var children: [Int32: [Int32]] = [:]
    for line in listing.text.split(separator: "\n") {
        let fields = line.split(separator: " ")
        guard fields.count == 2, let child = Int32(fields[0]), let parent = Int32(fields[1]) else { continue }
        children[parent, default: []].append(child)
    }
    var result: [Int32] = []
    var queue = [pid]
    while let current = queue.popLast() {
        for child in children[current] ?? [] {
            result.append(child)
            queue.append(child)
        }
    }
    return result
}

/// Arrête le processus ET ses descendants : SIGTERM, 2 s de grâce, puis SIGKILL.
func killTree(_ process: Process) {
    let pids = [process.processIdentifier] + descendants(of: process.processIdentifier)
    for pid in pids { _ = kill(pid, SIGTERM) }
    let grace = Date().addingTimeInterval(2)
    while process.isRunning && Date() < grace { Thread.sleep(forTimeInterval: 0.05) }   // audit:ignore sleep-call
    for pid in pids { _ = kill(pid, SIGKILL) }
}

func runCommand(_ executable: String, _ arguments: [String], cwd: String?, timeout: Double,
                environment: [String: String]? = nil) -> CommandResult {
    let raw = runRaw(executable, arguments, cwd: cwd, timeout: timeout, tailLimit: 8_000_000, environment: environment)
    // Un secret passé en argument ne doit pas ressortir dans le rapport : l'argument concerné est remplacé en entier.
    let shownCommand = ([executable] + arguments)
        .map { argument in splitLines(argument).contains { maskSecrets($0) != $0 } ? "(argument masqué)" : argument }
        .joined(separator: " ")
    var result = CommandResult(command: shownCommand,
                               exitCode: raw.exitCode,
                               timedOut: raw.timedOut,
                               durationSeconds: raw.duration,
                               outputTail: splitLines(String(raw.output.suffix(6000))).map(maskSecrets).joined(separator: "\n"))
    if raw.exitCode != 0 || raw.timedOut {
        let found = failureLines(in: raw.output)
        if !found.isEmpty { result.failureLines = found }
    }
    return result
}

let failureLine = rx(#": error: |^error: |✘ |Fatal error:|WARNING: \w+Sanitizer|unexpected signal|Test Case .* failed"#)

/// Lignes d'erreur d'une sortie de build ou de tests, sans doublon, 40 au plus.
func failureLines(in output: String) -> [String] {
    var seen = Set<String>()
    var found: [String] = []
    for line in splitLines(output) where !line.hasPrefix("◇") {   // « ◇ » : démarrage d'un test, pas un échec
        let range = NSRange(location: 0, length: line.utf16.count)
        guard failureLine.firstMatch(in: line, options: [], range: range) != nil else { continue }
        let short = maskSecrets(String(line.prefix(300)))
        if seen.insert(short).inserted { found.append(short) }
        if found.count == 40 { break }
    }
    return found
}

// MARK: - Nettoyage du code (commentaires et chaînes)

/// Saut de ligne au sens de git et du compilateur : « \n », « \r\n » ou « \r » seul.
/// (Character.isNewline accepte aussi U+2028 ou le saut de page, ce qui décalait les numéros de ligne.)
func isLineBreak(_ c: Character) -> Bool { return c == "\n" || c == "\r\n" || c == "\r" }

func splitLines(_ text: String) -> [String] {
    return text.split(omittingEmptySubsequences: false, whereSeparator: isLineBreak).map(String.init)
}

/// Retourne, pour chaque ligne : le code sans commentaires (chaînes conservées), le code sans commentaires ni
/// contenu des chaînes, et le texte des commentaires. Les parties retirées sont remplacées par
/// autant d'espaces (unités UTF-16) : les colonnes restent celles du fichier d'origine.
/// Gère les chaînes brutes #"…"#, les interpolations (leur code reste visible) et les regex #/…/# et /…/.
func sanitize(_ text: String) -> (code: [String], bare: [String], comments: [String]) {
    enum Mode { case normal, lineComment, blockComment, string, regex }
    struct Literal {
        var hashes = 0
        var multiline = false
        var parens = 0      // parenthèses ouvertes dans l'interpolation en cours
    }

    let chars = Array(text)
    let count = chars.count
    var mode = Mode.normal
    var depth = 0
    var literal = Literal()
    var interpolated: [Literal] = []   // chaînes interrompues par une interpolation
    var code: [String] = []
    var bare: [String] = []
    var comments: [String] = []
    var currentCode = ""
    var currentBare = ""
    var currentComment = ""
    var i = 0

    func at(_ k: Int) -> Character? { return k < count ? chars[k] : nil }
    func hashRun(_ k: Int) -> Int {
        var n = 0
        while at(k + n) == "#" { n += 1 }
        return n
    }
    func keep(_ length: Int) {
        for k in i..<min(count, i + length) {
            currentCode.append(chars[k])
            currentBare.append(chars[k])
        }
        i += length
    }
    func hide(_ length: Int, inCode: Bool) {
        for k in i..<min(count, i + length) {
            let width = String(chars[k]).utf16.count
            let blank = String(repeating: " ", count: width)
            currentBare += blank
            if inCode { currentCode.append(chars[k]) } else { currentCode += blank }
        }
        i += length
    }
    func onlySpacesToEndOfLine(_ k: Int) -> Bool {
        var j = k
        while let c = at(j), !isLineBreak(c) {
            if !c.isWhitespace { return false }
            j += 1
        }
        return true
    }

    /// « / » en position k ouvre-t-il une regex nue ? Il faut une position d'expression (et non d'opérateur),
    /// puis un « / » fermant sur la même ligne, sans espace avant, avec des parenthèses équilibrées.
    func opensBareRegex(_ k: Int) -> Bool {
        guard let next = at(k + 1), !next.isWhitespace else { return false }
        let before = currentCode.reversed().drop(while: { $0.isWhitespace })
        if let last = before.first, !"=([{,:;&|?+-*<^~".contains(last) {
            let word = String(before.prefix(while: { $0.isLetter || $0.isNumber || $0 == "_" }).reversed())
            guard ["return", "case", "in", "throw", "try", "await", "where", "else"].contains(word) else { return false }
        }
        var j = k + 1
        var parens = 0
        while let c = at(j), !isLineBreak(c) {
            if c == "\\" { j += 2; continue }
            if c == "(" { parens += 1 }
            if c == ")" { parens -= 1; if parens < 0 { return false } }
            if c == "/" { return !chars[j - 1].isWhitespace }
            j += 1
        }
        return false
    }

    if at(0) == "#" && at(1) == "!" { mode = .lineComment }   // shebang d'un script : pas du code

    while i < count {
        let c = chars[i]

        if isLineBreak(c) {
            code.append(currentCode)
            bare.append(currentBare)
            comments.append(currentComment)
            currentCode = ""
            currentBare = ""
            currentComment = ""
            if mode == .lineComment { mode = .normal }
            if mode == .regex && !literal.multiline { mode = .normal }
            if mode == .string && !literal.multiline { mode = .normal }
            if let last = interpolated.last, !last.multiline { interpolated.removeAll() }
            i += 1
            continue
        }

        switch mode {
        case .normal:
            if c == "/", at(i + 1) == "/" {
                mode = .lineComment
                currentComment += "//"
                i += 2
            } else if c == "/", at(i + 1) == "*" {
                mode = .blockComment
                depth = 1
                currentComment += "/*"
                hide(2, inCode: false)
            } else if c == "/", opensBareRegex(i) {
                literal = Literal()
                mode = .regex
                keep(1)
            } else if c == "\"" || c == "#" {
                let hashes = hashRun(i)
                if at(i + hashes) == "\"" {
                    let q = i + hashes
                    let multi = at(q + 1) == "\"" && at(q + 2) == "\"" && onlySpacesToEndOfLine(q + 3)
                    literal = Literal(hashes: hashes, multiline: multi)
                    mode = .string
                    keep(hashes + (multi ? 3 : 1))
                } else if hashes > 0 && at(i + hashes) == "/" {
                    literal = Literal(hashes: hashes, multiline: onlySpacesToEndOfLine(i + hashes + 1))
                    mode = .regex
                    keep(hashes + 1)
                } else {
                    keep(max(1, hashes))
                }
            } else if !interpolated.isEmpty && c == "(" {
                interpolated[interpolated.count - 1].parens += 1
                keep(1)
            } else if !interpolated.isEmpty && c == ")" {
                interpolated[interpolated.count - 1].parens -= 1
                if interpolated[interpolated.count - 1].parens == 0 {
                    literal = interpolated.removeLast()
                    mode = .string
                }
                keep(1)
            } else {
                keep(1)
            }

        case .lineComment:
            currentComment.append(c)
            i += 1

        case .blockComment:
            if c == "/", at(i + 1) == "*" {
                depth += 1
                currentComment += "/*"
                hide(2, inCode: false)
            } else if c == "*", at(i + 1) == "/" {
                depth -= 1
                currentComment += "*/"
                hide(2, inCode: false)
                if depth == 0 { mode = .normal }
            } else {
                currentComment.append(c)
                hide(1, inCode: false)
            }

        case .string:
            let quotes = literal.multiline ? 3 : 1
            let isQuote = c == "\"" && (!literal.multiline || (at(i + 1) == "\"" && at(i + 2) == "\""))
            if isQuote && hashRun(i + quotes) >= literal.hashes {
                keep(quotes + literal.hashes)
                mode = .normal
            } else if c == "\\", hashRun(i + 1) >= literal.hashes,
                      let next = at(i + 1 + literal.hashes), !isLineBreak(next) {
                if next == "(" {
                    hide(1 + literal.hashes, inCode: true)
                    keep(1)
                    var suspended = literal
                    suspended.parens = 1
                    interpolated.append(suspended)
                    mode = .normal
                } else {
                    hide(2 + literal.hashes, inCode: true)
                }
            } else {
                hide(1, inCode: true)
            }

        case .regex:
            if c == "/" && hashRun(i + 1) >= literal.hashes {
                keep(1 + literal.hashes)
                mode = .normal
            } else if c == "\\", let next = at(i + 1), !isLineBreak(next) {
                hide(2, inCode: true)
            } else {
                hide(1, inCode: true)
            }
        }
    }

    code.append(currentCode)
    bare.append(currentBare)
    comments.append(currentComment)
    return (code, bare, comments)
}

// MARK: - Règles

func makeRules() -> [Rule] {
    let rules: [Rule] = [
        Rule(id: "force-try", severity: .high, scope: .bare,
             regex: rx(#"\btry!"#),
             message: "try! : le programme plante si l'appel échoue.",
             hint: "Utiliser do/catch avec traitement explicite, ou propager l'erreur (throws).",
             lowerInTests: true),

        Rule(id: "force-cast", severity: .high, scope: .bare,
             regex: rx(#"\bas!"#),
             message: "as! : le programme plante si le type ne correspond pas.",
             hint: "Utiliser as? avec guard/if let et gérer le cas d'échec.",
             lowerInTests: true),

        Rule(id: "force-unwrap", severity: .medium, scope: .bare,
             regex: rx(#"(?<=[\w\)\]\}?>])!+"#),
             message: "Force unwrap (!) ou optionnel implicitement déballé : plante si la valeur est nil.",
             hint: "Utiliser guard let / if let / ?? ; justifier par un commentaire si l'invariant est garanti.",
             lowerInTests: true),

        Rule(id: "fatal-error", severity: .medium, scope: .bare,
             regex: rx(#"\b(fatalError|preconditionFailure)\s*\("#),
             message: "Arrêt brutal du programme.",
             hint: "Acceptable pour un invariant interne ; sinon renvoyer une erreur récupérable.",
             lowerInTests: true),

        Rule(id: "unsafe-api", severity: .medium, scope: .bare,
             regex: rx(#"\b(unsafeBitCast|withUnsafe\w*|Unsafe(Mutable)?(Raw)?(Buffer)?Pointer)\b"#),
             message: "API non sûre : plus de garde-fous mémoire du compilateur.",
             hint: "Vérifier durée de vie, bornes et alignement ; privilégier une API sûre si elle existe."),

        Rule(id: "shell-exec", severity: .medium, scope: .code,
             regex: rx(#"["']/(usr/)?bin/(ba|z)?sh["']"#),
             message: "Exécution via un shell : risque d'injection si des données externes sont interpolées.",
             hint: "Appeler l'exécutable directement avec un tableau d'arguments, sans « sh -c »."),

        Rule(id: "process-launch", severity: .low, scope: .bare,
             regex: rx(#"\b(Process|NSTask)\s*\(|(?<![.\w])(posix_spawn|popen|system)\s*\("#),
             message: "Lancement de processus externe.",
             hint: "Vérifier arguments non concaténés, lecture du pipe avant waitUntilExit, statut de sortie, délai maximal."),

        Rule(id: "dynamic-exec", severity: .medium, scope: .bare,
             regex: rx(#"\b(NSAppleScript|dlopen|NSExpression)\b"#),
             message: "Exécution/chargement dynamique de code ou d'expressions.",
             hint: "Vérifier que l'entrée n'est jamais contrôlée par un tiers."),

        Rule(id: "secret-literal", severity: .medium, scope: .code,
             regex: rx(##"(?i)(api[_-]?key|passw(or)?d|secret|token|private[_-]?key|cle[_-]?(api|secrete|privee)|mot[_-]?de[_-]?passe|mdp|jeton)\w*["']?\s*(:\s*[\w.<>\[\]]+[?!]?\s*)?[:=]\s*#*"[^"\s]{8,}""##),
             message: "Possible secret en dur (faux positifs fréquents).",
             hint: "Vérifier le contexte ; utiliser le Trousseau (Keychain) ou une variable d'environnement ; faire tourner le secret s'il est réel.",
             redact: true),

        // Portée .raw : un jeton laissé dans un commentaire est tout aussi exposé.
        Rule(id: "known-token", severity: .high, scope: .raw,
             regex: rx(#"\b(sk-[A-Za-z0-9_-]{20,}|[sr]k_live_[A-Za-z0-9]{16,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{35}|github_pat_[A-Za-z0-9_]{22,}|gh[pousr]_[A-Za-z0-9]{36,}|xox[baprs]-[A-Za-z0-9-]{10,})"#),
             message: "Chaîne ressemblant à un jeton d'API connu.",
             hint: "Retirer du code, révoquer et régénérer le jeton, nettoyer l'historique git.",
             redact: true),

        Rule(id: "insecure-http", severity: .low, scope: .code,
             regex: rx(#""http://(?!(localhost|127\.0\.0\.1|0\.0\.0\.0)([:/"?#\\]|$))"#),
             message: "URL HTTP non chiffrée.",
             hint: "Utiliser HTTPS (ignorer les espaces de noms XML/DTD)."),

        Rule(id: "tls-bypass", severity: .medium, scope: .code,
             regex: rx(#"URLCredential\s*\(\s*trust\s*:|NSAllowsArbitraryLoads|disableCertificateValidation"#),
             message: "Contournement possible de la validation TLS.",
             hint: "Vérifier que le certificat est réellement évalué avant d'accepter la confiance."),

        Rule(id: "weak-crypto", severity: .medium, scope: .bare,
             regex: rx(#"\b(CC_MD5|CC_SHA1|Insecure\.MD5|Insecure\.SHA1|kCCAlgorithmDES)\b"#),
             message: "Algorithme cryptographique faible ou obsolète.",
             hint: "Utiliser SHA-256+/AES-GCM/ChaCha20 (CryptoKit) ; ne jamais utiliser MD5/SHA-1 pour la sécurité."),

        Rule(id: "main-sync", severity: .medium, scope: .bare,
             regex: rx(#"DispatchQueue\.main\.sync\b"#),
             message: "DispatchQueue.main.sync : interblocage si appelé depuis le thread principal.",
             hint: "Utiliser async ou @MainActor."),

        Rule(id: "unchecked-concurrency", severity: .low, scope: .bare,
             regex: rx(#"@unchecked\s+Sendable|nonisolated\s*\(\s*unsafe\s*\)"#),
             message: "Contournement des vérifications de concurrence du compilateur.",
             hint: "Vérifier que l'accès est réellement synchronisé (verrou, actor, immuabilité)."),

        Rule(id: "lifecycle-check", severity: .info, scope: .bare,
             regex: rx(#"\baddObserver\s*\(|Timer\.scheduledTimer|\.sink\s*\{|\bunowned\b"#),
             message: "Objet à durée de vie à surveiller (observer, timer, abonnement, unowned).",
             hint: "Vérifier [weak self], removeObserver / invalidate / conservation du cancellable."),

        Rule(id: "resource-close", severity: .low, scope: .bare,
             regex: rx(#"\bFileHandle\s*\(\s*for(Reading|Writing|Updating)|\bfopen\s*\("#),
             message: "Ressource fichier ouverte manuellement.",
             hint: "Vérifier la fermeture sur tous les chemins (defer { try? handle.close() })."),

        Rule(id: "empty-catch", severity: .low, scope: .bare,
             regex: rx(#"\bcatch\b[^{}]*\{\s*\}"#),
             message: "Bloc catch vide : l'erreur est ignorée.",
             hint: "Journaliser, propager, ou documenter pourquoi l'ignorer est sûr.",
             wholeText: true),

        Rule(id: "swallowed-error", severity: .info, scope: .bare,
             regex: rx(#"\btry\?"#),
             message: "try? : l'erreur est convertie en nil, sa cause est perdue.",
             hint: "Vérifier que l'échec silencieux est voulu et que nil est géré."),

        Rule(id: "debug-output", severity: .info, scope: .bare,
             regex: rx(#"(?<![.\w])(print|debugPrint|dump|NSLog)\s*\("#),
             message: "Sortie de débogage.",
             hint: "Retirer ou remplacer par un journal (Logger) ; attention aux données sensibles."),

        Rule(id: "division-check", severity: .info, scope: .bare,
             regex: rx(#"[\w\)\]]!?\s*[/%]\s*[A-Za-z_(]"#),
             message: "Division ou modulo par une valeur variable.",
             hint: "Entiers : plantage si le diviseur est nul ou pour Int.min / -1 ; vérifier la garde. Flottants : NaN ou infini."),

        Rule(id: "int-conversion", severity: .info, scope: .bare,
             regex: rx(#"\bU?Int(8|16|32|64)?\(\s*(?!exactly\s*:|truncatingIfNeeded\s*:|clamping\s*:|bitPattern\s*:)[A-Za-z_]"#),
             message: "Conversion vers un entier : plante si la valeur Double est NaN, infinie ou hors plage ; tronque sans arrondir.",
             hint: "Utiliser Int(exactly:) ou un arrondi explicite (rounded()) ; ne pas calculer d'argent en Double."),

        Rule(id: "path-concat", severity: .info, scope: .code,
             regex: rx(#"\+\s*"/"\s*\+"#),
             message: "Chemin construit par concaténation de chaînes.",
             hint: "Utiliser URL.appendingPathComponent ; refuser « .. » et les liens symboliques sortant du dossier prévu."),

        Rule(id: "dateformat-week-year", severity: .medium, scope: .code,
             regex: rx(#""(?![^"\n]*ww)[^"\n]*(?<!Y)YYYY(?!Y)[^"\n]*""#),
             message: "Format de date avec YYYY (année « semaine ») : année fausse autour du 1er janvier.",
             hint: "Utiliser yyyy pour l'année calendaire."),

        Rule(id: "sleep-call", severity: .low, scope: .bare,
             regex: rx(#"(?<![.\w])(sleep|usleep)\s*\(|\bThread\.sleep\b"#),
             message: "Attente par sleep : bloque le fil courant et rend les tests fragiles.",
             hint: "Utiliser await/Task.sleep, une expectation XCTest ou une synchronisation explicite."),

        Rule(id: "todo-marker", severity: .info, scope: .raw,
             regex: rx(#"\b(TODO|FIXME|HACK|XXX)\b"#),
             message: "Marqueur de travail inachevé.",
             hint: "Traiter, ou ouvrir un ticket et retirer le marqueur.")
    ]
    return rules.map { rule in
        var filtered = rule
        filtered.needles = (ruleNeedles[rule.id] ?? []).map { Array($0.utf8) }
        return filtered
    }
}

// MARK: - Configuration (--config)

/// Règles qui portent sur plusieurs lignes (absentes de makeRules) : connues de --config et décrites dans le SARIF.
let multiLineRules: [(id: String, severity: Severity, summary: String)] = [
    ("pipe-wait-order", .medium, "waitUntilExit() sans lecture préalable du pipe."),
    ("test-without-assertion", .medium, "Test sans aucune assertion."),
    ("racy-shared-mutation", .medium, "Mutation d'un état capturé dans une fermeture concurrente."),
    ("long-file", .info, "Fichier très long.")
]

struct Config {
    var minSeverity: Severity? = nil
    var disabledRules: Set<String> = []
    var severityOverrides: [String: Severity] = [:]
    var literalUnwrapCalls: Set<String> = []
    var exclude: [NSRegularExpression] = []
    var fingerprint = ""   // empreinte du fichier : un changement invalide le manifeste

    func excludes(_ path: String) -> Bool {
        let range = NSRange(location: 0, length: path.utf16.count)
        return exclude.contains { $0.firstMatch(in: path, options: [], range: range) != nil }
    }

    /// Désactivation, sévérité imposée (définitive, y compris dans les tests) puis seuil min_severity.
    func apply(to findings: [Finding]) -> (kept: [Finding], dropped: Int) {
        var kept: [Finding] = []
        for var finding in findings {
            if disabledRules.contains(finding.rule) { continue }
            if let severity = severityOverrides[finding.rule] { finding.severity = severity }
            if let minimum = minSeverity, finding.severity.rank > minimum.rank { continue }
            kept.append(finding)
        }
        return (kept, findings.count - kept.count)
    }
}

/// Motif de chemin façon gitignore : « * » (sans /), « ** » (tout), « ? ». Sans « / » interne, le motif vaut à toute profondeur.
func globRegex(_ pattern: String) -> NSRegularExpression? {
    let trimmed = pattern.hasSuffix("/") ? String(pattern.dropLast()) : pattern
    let chars = Array(pattern.hasSuffix("/") ? pattern + "**" : pattern)
    var out = trimmed.contains("/") ? "^" : "^(?:.*/)?"
    var i = 0
    while i < chars.count {
        let isDouble = chars[i] == "*" && i + 1 < chars.count && chars[i + 1] == "*"
        if isDouble && i + 2 < chars.count && chars[i + 2] == "/" {
            out += "(?:.*/)?"
            i += 3
        } else if isDouble {
            out += ".*"
            i += 2
        } else {
            if chars[i] == "*" { out += "[^/]*" }
            else if chars[i] == "?" { out += "[^/]" }
            else { out += NSRegularExpression.escapedPattern(for: String(chars[i])) }
            i += 1
        }
    }
    return try? NSRegularExpression(pattern: out + "$")
}

/// Toute clé ou règle inconnue est une erreur : une faute de frappe ne doit pas passer en silence.
func parseConfig(_ data: Data, knownRules: Set<String>) -> (config: Config, error: String?) {
    var config = Config()
    guard let object = try? JSONSerialization.jsonObject(with: data), let root = object as? [String: Any] else {
        return (config, "JSON invalide (un objet est attendu).")
    }
    let unknown = Set(root.keys).subtracting(["version", "min_severity", "rules", "exclude", "force_unwrap_literal_calls"])
    guard unknown.isEmpty else { return (config, "clé(s) inconnue(s) : \(unknown.sorted().joined(separator: ", "))") }
    if let value = root["version"], (value as? Int) != 1 { return (config, "version : seule la valeur 1 est gérée.") }
    if let value = root["min_severity"] {
        guard let text = value as? String, let severity = Severity(rawValue: text) else {
            return (config, "min_severity : high, medium, low ou info.")
        }
        config.minSeverity = severity
    }
    if let value = root["rules"] {
        guard let map = value as? [String: Any] else { return (config, "rules : un objet est attendu.") }
        for (id, entry) in map {
            guard knownRules.contains(id) else { return (config, "règle inconnue : \(id)") }
            guard let settings = entry as? [String: Any], Set(settings.keys).isSubset(of: ["enabled", "severity"]) else {
                return (config, "rules.\(id) : seules les clés « enabled » et « severity » sont admises.")
            }
            if let flag = settings["enabled"] {
                guard let enabled = flag as? Bool else { return (config, "rules.\(id).enabled : true ou false.") }
                if !enabled { config.disabledRules.insert(id) }
            }
            if let level = settings["severity"] {
                guard let text = level as? String, let severity = Severity(rawValue: text) else {
                    return (config, "rules.\(id).severity : high, medium, low ou info.")
                }
                config.severityOverrides[id] = severity
            }
        }
    }
    if let value = root["exclude"] {
        guard let patterns = value as? [String] else { return (config, "exclude : liste de motifs attendue.") }
        for pattern in patterns {
            guard !pattern.isEmpty, let regex = globRegex(pattern) else { return (config, "exclude : motif invalide « \(pattern) ».") }
            config.exclude.append(regex)
        }
    }
    if let value = root["force_unwrap_literal_calls"] {
        guard let calls = value as? [String] else { return (config, "force_unwrap_literal_calls : liste de noms attendue.") }
        config.literalUnwrapCalls = Set(calls)
    }
    config.fingerprint = fnv1a64(data)
    return (config, nil)
}

/// Vrai si le « ! » en position `bang` suit un appel autorisé dont TOUS les arguments sont des littéraux, sur la même ligne.
/// `code` et `bare` ont les mêmes colonnes (UTF-16). Un appel sur plusieurs lignes reste signalé.
func isAllowedLiteralUnwrap(code: String, bare: String, bang: Int, allowed: Set<String>) -> Bool {
    let nsBare = NSString(string: bare)
    let nsCode = NSString(string: code)
    guard bang > 0, bang <= nsBare.length, bang <= nsCode.length, nsBare.character(at: bang - 1) == 41 else { return false }  // « ) »
    var depth = 0
    var open = bang - 1
    while open >= 0 {
        let unit = nsBare.character(at: open)
        if unit == 41 { depth += 1 }
        if unit == 40 {   // « ( »
            depth -= 1
            if depth == 0 { break }
        }
        open -= 1
    }
    guard open > 0 else { return false }
    let from = max(0, open - 200)   // un nom d'appel tient largement dans cette fenêtre
    let before = nsBare.substring(with: NSRange(location: from, length: open - from))
    guard let range = before.range(of: #"(?<![\w.])[A-Za-z_]\w*(\.[A-Za-z_]\w*)*$"#, options: .regularExpression) else { return false }
    var callee = String(before[range])
    if callee.hasSuffix(".init") { callee = String(callee.dropLast(5)) }
    guard allowed.contains(callee) else { return false }
    let arguments = nsCode.substring(with: NSRange(location: open + 1, length: bang - open - 2))
    let literal = ##"(?:[A-Za-z_]\w*\s*:\s*)?(?:"(?:[^"\\]|\\[^(])*"|#"(?:[^"\\]|\\(?!#))*"#|-?\d[\d_]*(?:\.\d+)?|true|false|nil|\.[A-Za-z_]\w*)"##
    return arguments.range(of: "^\\s*\(literal)(?:\\s*,\\s*\(literal))*\\s*$", options: .regularExpression) != nil
}

// MARK: - Référence (--baseline)

/// Clé d'un constat connu : fichier + règle + empreinte de la ligne. Le numéro de ligne n'en fait pas partie.
struct BaselineEntry: Codable {
    let file: String
    let rule: String
    let contentHash: String
    var count: Int
}

struct Baseline: Codable {
    var version: Int
    var tool: String
    var entries: [BaselineEntry]
}

func baselineKey(file: String, rule: String, contentHash: String) -> String {
    return file + "\u{0}" + rule + "\u{0}" + contentHash
}

func makeBaseline(_ findings: [Finding]) -> Baseline {
    var entries: [String: BaselineEntry] = [:]
    for finding in findings {
        let hash = finding.contentHash ?? ""
        let key = baselineKey(file: finding.file, rule: finding.rule, contentHash: hash)
        entries[key, default: BaselineEntry(file: finding.file, rule: finding.rule, contentHash: hash, count: 0)].count += 1
    }
    let ordered = entries.keys.sorted().compactMap { entries[$0] }
    return Baseline(version: 1, tool: "audit-helper " + toolVersion, entries: ordered)
}

/// Masque les constats déjà connus, autant de fois qu'ils sont comptés. Un constat high n'est JAMAIS masqué.
func applyBaseline(_ baseline: Baseline, to findings: [Finding]) -> (kept: [Finding], suppressed: Int, stale: Int) {
    var remaining: [String: Int] = [:]
    for entry in baseline.entries {
        remaining[baselineKey(file: entry.file, rule: entry.rule, contentHash: entry.contentHash), default: 0] += entry.count
    }
    var kept: [Finding] = []
    var suppressed = 0
    for var finding in findings {
        let key = baselineKey(file: finding.file, rule: finding.rule, contentHash: finding.contentHash ?? "")
        if let left = remaining[key], left > 0 {
            remaining[key] = left - 1
            if finding.severity != .high {
                suppressed += 1
                continue
            }
            finding.baselineState = "unchanged"
        } else {
            finding.baselineState = "new"
        }
        kept.append(finding)
    }
    return (kept, suppressed, remaining.values.reduce(0, +))
}

// MARK: - SARIF 2.1.0 (--sarif)

/// Règles de sécurité : GitHub les classe en alertes de sécurité d'après « security-severity ».
let securitySeverity: [String: String] = [
    "known-token": "9.0", "secret-literal": "7.5", "tls-bypass": "7.4", "shell-exec": "6.5",
    "dynamic-exec": "6.0", "weak-crypto": "5.9", "insecure-http": "4.0"
]

func sarifLevel(_ severity: Severity) -> String {
    switch severity {
    case .high: return "error"
    case .medium: return "warning"
    case .low, .info: return "note"
    }
}

/// `uriPrefix` : chemin du dossier analysé depuis la racine git, attendu par GitHub.
/// Empreinte : règle + chemin + contenu de la ligne + rang parmi les identiques — stable quand les lignes se décalent.
func sarifDocument(findings: [Finding], rules: [Rule], uriPrefix: String,
                   notes: [String], successful: Bool) -> [String: Any] {
    var catalog: [(id: String, severity: Severity, summary: String, help: String)] =
        rules.map { ($0.id, $0.severity, $0.message, $0.hint) }
    catalog += multiLineRules.map { ($0.id, $0.severity, $0.summary, $0.summary) }
    var indexes: [String: Int] = [:]
    for (position, rule) in catalog.enumerated() { indexes[rule.id] = position }

    let descriptors: [[String: Any]] = catalog.map { rule in
        var properties: [String: Any] = ["tags": ["swift"]]
        if let score = securitySeverity[rule.id] { properties = ["tags": ["swift", "security"], "security-severity": score] }
        return ["id": rule.id,
                "shortDescription": ["text": rule.summary],
                "help": ["text": rule.help],
                "defaultConfiguration": ["level": sarifLevel(rule.severity)],
                "properties": properties]
    }

    var allowed = CharacterSet.urlPathAllowed
    allowed.remove(charactersIn: ":")
    var occurrences: [String: Int] = [:]
    var notes = notes
    if findings.count > 25_000 {
        notes.append("SARIF tronqué : \(findings.count - 25_000) constat(s) au-delà de 25 000 ne sont pas listés ici (le texte et le JSON ont la limite --max-findings).")
    }
    let results: [[String: Any]] = findings.prefix(25_000).map { finding in
        let path = uriPrefix + finding.file
        let key = fnv1a64(Data((finding.rule + "\u{0}" + path + "\u{0}" + (finding.contentHash ?? "")).utf8))
        occurrences[key, default: 0] += 1
        let location: [String: Any] = ["physicalLocation": [
            "artifactLocation": ["uri": path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path, "uriBaseId": "%SRCROOT%"],
            "region": ["startLine": finding.line, "startColumn": finding.column]
        ]]
        var result: [String: Any] = [
            "ruleId": finding.rule,
            "level": sarifLevel(finding.severity),
            "message": ["text": finding.message + " " + finding.hint],
            "locations": [location],
            "partialFingerprints": ["primaryLocationLineHash": "\(key):\(occurrences[key] ?? 1)"]
        ]
        if let index = indexes[finding.rule] { result["ruleIndex"] = index }
        if let state = finding.baselineState { result["baselineState"] = state }
        return result
    }

    let invocation: [String: Any] = [
        "executionSuccessful": successful,
        "toolExecutionNotifications": notes.map { ["level": "note", "message": ["text": $0]] }
    ]
    let run: [String: Any] = [
        "tool": ["driver": ["name": "audit-helper", "version": toolVersion, "semanticVersion": toolVersion, "rules": descriptors]],
        "columnKind": "utf16CodeUnits",
        "invocations": [invocation],
        "results": results
    ]
    return ["$schema": "https://json.schemastore.org/sarif-2.1.0.json", "version": "2.1.0", "runs": [run]]
}

// Expressions des contrôles multi-lignes : compilées une seule fois, pas à chaque fichier.
let funcRegex = rx(#"\bfunc\s+(\w+)\s*\(([^)]*)\)"#)
let survivalName = rx(#"(?i)survive|nevercrash|doesnotcrash|nocrash|notcrash"#)
let promiseName = rx(#"(?i)corrupt|correct|valid|equal|match|return|produce|preserve|keep|output|result|restor|roundtrip"#)
let assertion = rx(#"XCT\w+|#expect|#require|Issue\.record|\b(assert|verify|expect|check)\w*\s*\(|\bwait\s*\(|\bfulfill\w*\s*\(|\bexpectation\s*\("#)
let concurrentEntry = rx(#"DispatchQueue\.concurrentPerform\s*\(|DispatchQueue\.global\s*\([^)]*\)\s*\.async\b|Task\.detached\b|\.addTask\b|\bThread\.detachNewThread\b"#)
let mutation = rx(#"(?<![\w.])([A-Za-z_]\w*)(?:\??\.[A-Za-z_]\w*|\[[^\]]*\])*\s*(?:\+=|-=|\*=|/=|\+\+|--|\.(?:append|insert|remove\w*|popLast|updateValue)\s*\()"#)
let declaration = rx(#"\b(?:var|let)\s+([A-Za-z_]\w*)"#)
let guarded = rx(#"\.lock\s*\(\)|\bwithLock\b|NSLock|unfair|OSAllocatedUnfairLock|\.sync\s*(\(|\{)|\.wait\s*\(|Atomic|Mutex|\bsynchronized\b"#)

// MARK: - Arbre syntaxique (facultatif)

/// Règles dont l'arbre syntaxique donne la position exacte, à la place de l'expression régulière.
let syntaxRules: Set<String> = ["force-unwrap", "force-try", "force-cast", "empty-catch"]

#if canImport(SwiftSyntax) && canImport(SwiftParser)
let syntaxAvailable = true

private final class ExactVisitor: SyntaxVisitor {
    var found: [(rule: String, position: AbsolutePosition)] = []
    private func note(_ rule: String, _ token: TokenSyntax) {
        found.append((rule, token.positionAfterSkippingLeadingTrivia))
    }
    override func visit(_ node: ForceUnwrapExprSyntax) -> SyntaxVisitorContinueKind {
        note("force-unwrap", node.exclamationMark)
        return .visitChildren
    }
    override func visit(_ node: ImplicitlyUnwrappedOptionalTypeSyntax) -> SyntaxVisitorContinueKind {
        note("force-unwrap", node.exclamationMark)
        return .visitChildren
    }
    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
        if node.questionOrExclamationMark?.text == "!" { note("force-try", node.tryKeyword) }
        return .visitChildren
    }
    override func visit(_ node: UnresolvedAsExprSyntax) -> SyntaxVisitorContinueKind {
        if node.questionOrExclamationMark?.text == "!" { note("force-cast", node.asKeyword) }
        return .visitChildren
    }
    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        if node.questionOrExclamationMark?.text == "!" { note("force-cast", node.asKeyword) }
        return .visitChildren
    }
    override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
        if node.body.statements.isEmpty { note("empty-catch", node.catchKeyword) }
        return .visitChildren
    }
}

/// Pour chaque règle exacte : les colonnes (UTF-16, à partir de 0) trouvées sur chaque ligne (à partir de 0).
func syntaxLocations(_ text: String, lines: [String]) -> [String: [Int: [Int]]]? {
    let tree = Parser.parse(source: text)
    let converter = SourceLocationConverter(fileName: "", tree: tree)
    let visitor = ExactVisitor(viewMode: .sourceAccurate)
    visitor.walk(tree)
    var result: [String: [Int: [Int]]] = [:]
    for rule in syntaxRules { result[rule] = [:] }
    var widths: [Int: [Int]] = [:]   // par ligne : colonne UTF-16 de chaque octet UTF-8
    for entry in visitor.found {
        let location = converter.location(for: entry.position)
        let line = location.line - 1
        guard line >= 0, line < lines.count else { continue }
        if widths[line] == nil {
            var map: [Int] = []
            var column = 0
            for scalar in lines[line].unicodeScalars {
                for _ in 0..<scalar.utf8.count { map.append(column) }
                column += scalar.utf16.count
            }
            widths[line] = map
        }
        let map = widths[line] ?? []
        let offset = location.column - 1
        result[entry.rule, default: [:]][line, default: []].append(offset < map.count ? map[offset] : offset)
    }
    return result
}
#else
let syntaxAvailable = false
func syntaxLocations(_ text: String, lines: [String]) -> [String: [Int: [Int]]]? { return nil }
#endif

// MARK: - Note d'un rapport contre un banc de défauts plantés

/// Réponses : « id<TAB>fichier<TAB>ligne<TAB>defaut|leurre<TAB>gravité<TAB>description ». Une citation « fichier.swift:ligne »
/// compte si elle tombe à 2 lignes près ; les lignes du rapport marquées RÉFUTÉ ou « faux positif » sont ignorées.
func scoreReport(answers: String, report: String) -> (found: [String], missed: [String], decoysCited: [String], other: Int,
                                                      defects: Int, decoys: Int)? {
    struct Item { let id, file, kind, severity, text: String; let line: Int }
    let items: [Item] = splitLines(answers).compactMap { row in
        let cells = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard cells.count == 6, let line = Int(cells[2]), cells[3] == "defaut" || cells[3] == "leurre" else { return nil }
        return Item(id: cells[0], file: cells[1], kind: cells[3], severity: cells[4], text: cells[5], line: line)
    }
    guard !items.isEmpty else { return nil }
    let citation = rx(#"([\p{L}\p{N}_+.\-]+\.swift):(\d+)"#)
    var citations: [(file: String, line: Int)] = []
    for row in splitLines(report) {
        let lowered = row.lowercased()
        if lowered.contains("réfuté") || lowered.contains("faux positif") { continue }
        let ns = NSString(string: row)
        for match in citation.matches(in: row, options: [], range: NSRange(location: 0, length: ns.length)) {
            citations.append((ns.substring(with: match.range(at: 1)), Int(ns.substring(with: match.range(at: 2))) ?? 0))
        }
    }
    func cited(_ item: Item) -> Bool { return citations.contains { $0.file == item.file && abs($0.line - item.line) <= 2 } }
    func label(_ item: Item) -> String { return "\(item.id) [\(item.severity)] \(item.file):\(item.line) — \(item.text)" }
    let defects = items.filter { $0.kind == "defaut" }
    let decoys = items.filter { $0.kind == "leurre" }
    let outside = Set(citations.filter { c in !items.contains { $0.file == c.file && abs($0.line - c.line) <= 2 } }.map { "\($0.file):\($0.line)" })
    return (defects.filter(cited).map(label), defects.filter { !cited($0) }.map(label), decoys.filter(cited).map(label),
            outside.count, defects.count, decoys.count)
}

func runScore(answers: String, report: String) -> Int32 {
    guard let expected = try? String(contentsOfFile: answers, encoding: .utf8) else { fail("Réponses illisibles : \(answers)") }
    guard let written = try? String(contentsOfFile: report, encoding: .utf8) else { fail("Rapport illisible : \(report)") }
    guard let score = scoreReport(answers: expected, report: written) else { fail("Aucune réponse lisible dans \(answers)") }
    print("Défauts trouvés : \(score.found.count)/\(score.defects) (\(score.found.count * 100 / max(1, score.defects)) %)")
    print("Leurres signalés à tort : \(score.decoysCited.count)/\(score.decoys)")
    print("Citations hors banc : \(score.other) (à relire : vrais défauts non prévus ou faux positifs)")
    for entry in score.missed { print("  RATÉ    \(entry)") }
    for entry in score.decoysCited { print("  LEURRE  \(entry)") }
    return 0
}

// MARK: - Carte sémantique : l'idée de l'utilisateur comparée au projet

/// Une relation entre deux concepts. `wanted` et `wish` viennent de l'utilisateur, `readings` et `seen` de lectures du projet.
struct SemanticLink {
    let a, b, wanted: String
    /// L'importance a été supposée par l'agent (« essentiel? ») : à faire confirmer.
    let assumed: Bool
    /// Une valeur par lecture indépendante, dans le même ordre sur toute la carte.
    let readings: [String]
    let wish, seen: String
    /// Ce que montre le projet ; « ? » dès que deux lectures se contredisent.
    var project: String { return Set(readings).count == 1 ? readings[0] : "?" }
    func involves(_ concept: String) -> Bool { return a == concept || b == concept }
}

struct SemanticMap {
    var links: [SemanticLink] = []
    var concepts: [String] = []
    /// Relations d'un concept piège (« !Nom ») : elles ne servent qu'à éprouver les lecteurs.
    var decoys: [SemanticLink] = []
    var error: String? = nil
}

/// Lignes de 5 ou 6 colonnes séparées par des tabulations ; « # » : commentaire.
/// concept A, concept B, voulu, projet (une ou plusieurs lectures séparées par « / »), lien voulu, lien constaté.
func parseSemanticMap(_ text: String) -> SemanticMap {
    var map = SemanticMap()
    var spelling: [String: String] = [:]
    var seen: Set<[String]> = []
    func failure(_ index: Int, _ message: String) -> SemanticMap { return SemanticMap(error: "ligne \(index + 1) : \(message)") }
    for (index, row) in splitLines(text).enumerated() {
        let trimmed = row.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { continue }
        if trimmed.hasPrefix("#") {
            // « #tag » suivi de colonnes serait un concept pris pour un commentaire : un manque disparaîtrait sans bruit.
            if trimmed == "#" || trimmed.hasPrefix("# ") || !trimmed.contains("\t") { continue }
            return failure(index, "commentaire ou concept ? Un commentaire s'écrit « # » suivi d'une espace ; un concept ne commence pas par « # »")
        }
        let cells = row.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard cells.count == 5 || cells.count == 6 else {
            return failure(index, "5 ou 6 colonnes séparées par des tabulations attendues, \(cells.count) lue(s)")
        }
        guard !cells[0].isEmpty, !cells[1].isEmpty, cells[0] != cells[1] else { return failure(index, "deux concepts différents attendus") }
        for name in cells[0...1] {
            let key = name.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
                .split(whereSeparator: { $0.isWhitespace || "'’‘-‐‑–_".contains($0) }).joined(separator: " ")
            if let known = spelling[key], known != name { return failure(index, "« \(name) » et « \(known) » : une seule écriture par concept") }
            spelling[key] = name
        }
        let marked = cells[2] == "essentiel?" || cells[2] == "utile?"
        let wanted = marked ? String(cells[2].dropLast()) : cells[2]
        // Carte de la 5.0 : la 5e colonne était une « source », citation, fichier:ligne ou mention « importance supposée ».
        let old = cells.count == 5
        let assumed = marked || (old && (wanted == "essentiel" || wanted == "utile") && cells[4].localizedCaseInsensitiveContains("importance supposée"))
        let isPlace = old && cells[4].range(of: "[^ :]+\\.[A-Za-z]+:[0-9]+", options: .regularExpression) != nil
        guard ["essentiel", "utile", "non", "?"].contains(wanted) else {
            return failure(index, "voulu = essentiel, utile, non ou ? (essentiel? ou utile? si l'importance est supposée)")
        }
        let readings = cells[3].split(separator: "/", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard readings.allSatisfy({ ["présent", "partiel", "absent", "?"].contains($0) }) else {
            return failure(index, "projet = présent, partiel, absent ou ? (plusieurs lectures : présent/absent)")
        }
        guard seen.insert([cells[0], cells[1]].sorted()).inserted else { return failure(index, "relation déjà décrite") }
        let link = SemanticLink(a: cells[0], b: cells[1], wanted: wanted, assumed: assumed, readings: readings,
                                wish: isPlace ? "" : cells[4], seen: isPlace ? cells[4] : (old ? "" : cells[5]))
        if cells[0...1].contains(where: { $0.hasPrefix("!") }) { map.decoys.append(link); continue }
        for name in cells[0...1] where !map.concepts.contains(name) { map.concepts.append(name) }
        map.links.append(link)
    }
    return map
}

/// Mesures déduites des seules réponses de l'utilisateur : aucune note n'est attribuée par un modèle.
/// Le sens d'un concept tient à ses relations avec tous les autres : la lecture se fait donc concept par concept (sa
/// « signature »), et non en additionnant des relations isolées.
func semanticReport(_ map: SemanticMap) -> (state: String, text: String) {
    let concepts = map.concepts
    let allReadings = (map.links + map.decoys).map { $0.readings.count }
    let readers = allReadings.max() ?? 1
    let uneven = allReadings.filter { $0 < readers }.count
    /// Une lecture qui manque est une inconnue, jamais un accord.
    func complete(_ link: SemanticLink) -> SemanticLink {
        let missing = Array(repeating: "?", count: readers - link.readings.count)
        return SemanticLink(a: link.a, b: link.b, wanted: link.wanted, assumed: link.assumed, readings: link.readings + missing, wish: link.wish, seen: link.seen)
    }
    let links = map.links.map(complete), decoys = map.decoys.map(complete)
    func name(_ link: SemanticLink) -> String { return "\(link.a) — \(link.b)" }
    func detail(_ link: SemanticLink) -> String {
        let notes = [link.wish, link.seen].filter { !$0.isEmpty }.joined(separator: " ; ")
        return name(link) + (notes.isEmpty ? "" : " (\(notes))")
    }
    func isWanted(_ link: SemanticLink) -> Bool { return link.wanted == "essentiel" || link.wanted == "utile" }
    func disagree(_ link: SemanticLink) -> Bool { return Set(link.readings).count > 1 }
    /// Au plus `limit` lignes : une liste que personne ne lit cache ce qui compte.
    func list(_ label: String, _ items: [String], limit: Int = 5) -> [String] {
        let width = 19
        let head = label + String(repeating: " ", count: max(1, width - label.count))
        return items.prefix(limit).map { "  " + head + $0 } + (items.count > limit ? ["  (\(items.count - limit) autre(s) : voir la carte)"] : [])
    }

    var byPair: [[String]: SemanticLink] = [:]
    for link in links { byPair[[link.a, link.b].sorted()] = link }
    func link(_ a: String, _ b: String) -> SemanticLink? { return byPair[[a, b].sorted()] }
    /// Un concept entièrement écarté (« pas de quarantaine ») est une seule décision, pas une par relation. Il faut un « non »
    /// avec chacun des autres : une relation jamais abordée reste indécise.
    let excluded = Set(concepts.filter { concept in
        let own = links.filter { $0.involves(concept) }
        return own.count == concepts.count - 1 && own.allSatisfy { $0.wanted == "non" }
    })
    let active = concepts.filter { !excluded.contains($0) }
    let inPlay = links.filter { !excluded.contains($0.a) && !excluded.contains($0.b) }
    let possible = active.count * (active.count - 1) / 2
    let decided = inPlay.filter { $0.wanted != "?" }
    let wanted = links.filter(isWanted)
    /// Une importance supposée par l'agent ne compte pas comme essentielle tant que l'utilisateur ne l'a pas confirmée.
    let essential = links.filter { $0.wanted == "essentiel" && !$0.assumed }
    let extra = links.filter { $0.wanted == "non" && ($0.project == "présent" || $0.project == "partiel") }

    func symbol(_ link: SemanticLink?) -> String {
        guard let link = link else { return "·" }
        switch (link.wanted, link.project) {
        case ("?", "présent"): return "+"
        case ("?", _), (_, "?"): return "?"
        case ("non", "absent"): return "-"
        case ("non", _): return "x"
        case (_, "présent"): return "●"
        case (_, "partiel"): return "◐"
        default: return "○"
        }
    }
    var out = ["Carte sémantique : \(concepts.count) concepts, \(possible) relation\(possible > 1 ? "s" : "") à décider"
               + (excluded.isEmpty ? "" : " (écarté en entier : \(concepts.filter(excluded.contains).joined(separator: ", ")))"), ""]
    let width = String(concepts.count).count + 1
    func pad(_ text: String) -> String { return String(repeating: " ", count: max(0, width - text.count)) + text }
    out.append(pad("") + concepts.indices.map { pad(String($0 + 1)) }.joined())
    for (row, concept) in concepts.enumerated() {
        let cells = concepts.enumerated().map { column, other in pad(row == column ? "\\" : symbol(link(concept, other))) }
        out.append(pad(String(row + 1)) + cells.joined() + "  " + concept)
    }
    out.append("● voulu et présent · ◐ voulu, partiel · ○ voulu, absent · x présent mais non voulu · - écarté")
    out.append("+ dans le projet, l'utilisateur n'en a rien dit · ? à trancher ou à vérifier · · jamais abordé")
    out.append("")

    // Les lecteurs : combien, et s'accordent-ils ?
    let twice = map.links.filter { $0.readings.count == readers }
    if readers < 2 {
        out.append("Lectures du projet : une seule. Leur stabilité n'est pas mesurée : un changement d'une ou deux relations ne prouve rien.")
    } else {
        out.append("Lectures du projet : \(readers), en désaccord sur \(twice.filter(disagree).count) relation(s) sur \(twice.count)."
                   + " Un progrès plus petit que ce désaccord n'est pas établi.")
        if uneven > 0 { out.append("LECTURES INÉGALES : \(uneven) relation(s) n'ont pas été lues \(readers) fois ; la lecture manquante compte comme « ? ».") }
    }
    let fooled = decoys.filter { $0.readings.contains { $0 == "présent" || $0 == "partiel" } }
    if !fooled.isEmpty { out.append("LECTURE DOUTEUSE : le concept piège est vu dans le projet (\(fooled.map(name).joined(separator: ", "))). Refaire cette lecture.") }
    else if decoys.isEmpty { out.append("Concept piège : aucun, les lecteurs ne sont pas éprouvés.") }
    else if decoys.contains(where: { $0.readings.contains("?") }) {
        out.append("Concept piège : sans réponse (« ? ») sur au moins une relation, les lecteurs ne sont pas vraiment éprouvés.")
    } else { out.append("Concept piège : écarté sur \(decoys.count) relation(s) sur \(decoys.count).") }
    out.append("")

    // Signatures : une relation n'y entre que décidée par l'utilisateur et vue de la même façon par tous les lecteurs.
    out.append("Signature de chaque concept (ses relations avec tous les autres)")
    var signatures: [(concept: String, known: Int, common: Int, union: Int)] = []
    let nameWidth = active.map { $0.count }.max() ?? 0
    for concept in active {
        let own = decided.filter { $0.involves(concept) }
        let sure = own.filter { $0.project != "?" }
        let common = sure.filter { isWanted($0) && $0.project == "présent" }.count
        let union = sure.filter { isWanted($0) || $0.project != "absent" }.count
        signatures.append((concept, own.count, common, union))
        out.append("  " + concept + String(repeating: " ", count: nameWidth - concept.count)
                   + "  décidée \(own.count)/\(active.count - 1)   commune à l'idée et au projet " + (union == 0 ? "—" : "\(common)/\(union)"))
    }
    if let worst = signatures.filter({ $0.union > $0.common }).max(by: { ($0.union - $0.common) * $1.union < ($1.union - $1.common) * $0.union }) {
        let far = signatures.filter { $0.union > 0 && $0.common * worst.union == worst.common * $0.union }.map { $0.concept }
        out.append("Le plus éloigné de l'idée : \(far.joined(separator: ", "))")
    }
    out.append("")
    let assumed = links.filter { $0.assumed }
    out.append("Relations voulues et présentes : \(wanted.filter { $0.project == "présent" }.count)/\(wanted.count), dont essentielles "
               + "\(essential.filter { $0.project == "présent" }.count)/\(essential.count)"
               + " — sur \(decided.count) relation(s) décidée(s), \(possible - decided.count) encore indécise(s)")

    out += list("MANQUE ESSENTIEL", essential.filter { $0.project == "absent" }.map(detail), limit: Int.max)
    out += list("MANQUE", wanted.filter { $0.wanted == "utile" && $0.project == "absent" }.map(detail), limit: Int.max)
    out += list("PARTIEL", wanted.filter { $0.project == "partiel" }.map(detail), limit: Int.max)
    out += list("EN TROP", extra.map(detail), limit: Int.max)
    out += list("À CONFIRMER", assumed.map { name($0) + " (importance supposée : \($0.wanted))" }, limit: Int.max)
    out += list("À VÉRIFIER", links.filter { $0.wanted != "?" && $0.project == "?" }.map { name($0) + " (lectures : \($0.readings.joined(separator: "/")))" }, limit: Int.max)
    for concept in active where !wanted.contains(where: { $0.involves(concept) })
        && links.contains(where: { $0.involves(concept) && $0.wanted != "non" }) { out += list("ISOLÉ", [concept]) }

    // Même lien, même sens ? Seuls des mots le disent : les deux phrases sont montrées côte à côte.
    let worded = wanted.filter { !$0.wish.isEmpty && !$0.seen.isEmpty }
    if !worded.isEmpty {
        out.append("Même lien, même sens ? (à lire avec l'utilisateur)")
        for link in worded { out.append("  \(name(link))\n      voulu    : \(link.wish)\n      constaté : \(link.seen)") }
    }

    // Questions : d'abord celles dont la réponse peut révéler un manque, donc ouvrir une construction.
    let open = inPlay.filter { $0.wanted == "?" }
    let useful = open.filter { $0.project != "présent" }
    var weight: [String: Int] = [:]
    for link in useful { weight[link.a, default: 0] += 1; weight[link.b, default: 0] += 1 }
    let ordered = useful.enumerated().sorted { left, right in
        let l = max(weight[left.element.a] ?? 0, weight[left.element.b] ?? 0), r = max(weight[right.element.a] ?? 0, weight[right.element.b] ?? 0)
        return (r, left.offset) < (l, right.offset)
    }.map { $0.element }
    if !open.isEmpty { out.append("Questions : \(useful.count) sur \(open.count) peuvent révéler un manque") }
    if let first = active.max(by: { (weight[$0] ?? 0) < (weight[$1] ?? 0) }), let count = weight[first], count > 1 {
        out.append("  Commencer par le concept « \(first) » (\(count) d'entre elles)")
    }
    out += list("À DEMANDER", ordered.map { "\(name($0)) (\($0.readings.joined(separator: "/")))" + ($0.seen.isEmpty ? "" : " : \($0.seen)") })
    out += list("JAMAIS DIT", open.filter { $0.project == "présent" }.map { name($0) + ($0.seen.isEmpty ? "" : " (\($0.seen))") })

    // Pistes : deux concepts que l'utilisateur n'a pas rapprochés, absents du projet, mais reliés à un même troisième.
    var neighbours: [String: Set<String>] = [:]
    for link in wanted { neighbours[link.a, default: []].insert(link.b); neighbours[link.b, default: []].insert(link.a) }
    var leads: [(count: Int, text: String)] = []
    for i in active.indices {
        for j in active.indices where j > i {
            let known = link(active[i], active[j])
            guard known == nil || (known?.wanted == "?" && (known?.project == "absent" || known?.project == "?")) else { continue }
            let common = (neighbours[active[i]] ?? []).intersection(neighbours[active[j]] ?? [])
            if !common.isEmpty { leads.append((common.count, "\(active[i]) — \(active[j]), par \(common.sorted().joined(separator: ", "))")) }
        }
    }
    out += list("PISTE", leads.enumerated().sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }.map { $0.element.text }, limit: Int.max)

    // Un manque constaté l'emporte sur une inconnue : il est déjà prouvé.
    let base = essential.isEmpty ? wanted : essential
    let state: String
    let unconfirmed = links.contains { $0.assumed && $0.wanted == "essentiel" && $0.project != "présent" }
    if !fooled.isEmpty { state = "NON MESURÉ" }   // une lecture trompée ne prouve rien, pas même un manque
    else if base.contains(where: { $0.project == "absent" || $0.project == "partiel" }) { state = "NON ATTEINT" }
    else if base.isEmpty || unconfirmed || base.contains(where: { $0.project == "?" }) { state = "NON MESURÉ" }
    else { state = "À VALIDER PAR L'UTILISATEUR" }
    out.append("ÉTAT SÉMANTIQUE : \(state)")
    return (state, out.joined(separator: "\n"))
}

func runSemanticMap(_ path: String) -> Int32 {
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { fail("Carte illisible : \(path)") }
    let map = parseSemanticMap(text)
    if let error = map.error { fail("Carte invalide, \(error)") }
    guard !map.links.isEmpty else { fail("Carte vide : \(path)") }
    guard map.concepts.count <= 30 else { fail("\(map.concepts.count) concepts : au-delà de 30 la carte ne se lit plus d'un regard. Regrouper (5 à 9 conseillés).") }
    print(semanticReport(map).text)
    return 0
}

// MARK: - Analyse d'un fichier

/// Intervalle de lignes [ouverture, fermeture] du bloc « { … } » qui s'ouvre à partir de la ligne `start`
/// (sur cette ligne après `firstLineText`, ou au plus `openWithin` lignes plus bas), en comptant les accolades
/// du code nettoyé. nil si aucun bloc équilibré n'est trouvé.
/// `tooLong` passe à vrai quand le bloc dépasse `limit` lignes : le contrôle est alors sauté, et l'appelant doit le dire.
func blockRange(_ lines: [String], from start: Int, firstLineText: String, openWithin: Int, limit: Int = 300,
                tooLong: inout Bool) -> (open: Int, close: Int)? {
    var depth = 0
    var opened = false
    var openLine = start
    var index = start
    while index < lines.count && index - start <= limit {
        let text = (index == start) ? firstLineText : lines[index]
        for ch in text {
            if ch == "{" {
                if !opened {
                    opened = true
                    openLine = index
                }
                depth += 1
            } else if ch == "}" && opened {
                depth -= 1
                if depth == 0 { return (openLine, index) }
            }
        }
        if !opened && index - start >= openWithin { return nil }
        index += 1
    }
    if opened && index < lines.count { tooLong = true }
    return nil
}

/// « audit:ignore » ne compte que dans un commentaire : sur la ligne du constat, ou sur une ligne de commentaire seule au-dessus.
func isSuppressed(comments: [String], code: [String], index: Int, ruleId: String) -> Bool {
    for k in [index, index - 1] where k >= 0 && k < comments.count {
        if k != index, !code[k].trimmingCharacters(in: .whitespaces).isEmpty { continue }
        let comment = comments[k]
        guard let range = comment.range(of: "audit:ignore") else { continue }
        var rest = String(comment[range.upperBound...])
        if let end = rest.range(of: "*/") { rest = String(rest[..<end.lowerBound]) }
        rest = rest.trimmingCharacters(in: .whitespaces)
        if rest.isEmpty || rest.contains(ruleId) { return true }
    }
    return false
}

/// Indices qu'une ligne porte un secret au-delà des règles : mot de passe dans une URL, ou nom sensible près d'une valeur.
let urlCredential = rx(#"://[^/\s:@"']+:[^/\s@"']+@"#)
let sensitiveName = rx(#"(?i)api[_-]?key|passw(or)?d|mot[ _-]?de[ _-]?passe|mdp|jeton|cle[_-]?(api|secrete|privee)|secret|token|private[_-]?key|credential|authorization"#)

let secretRules = makeRules().filter { $0.redact }

/// Masque une ligne de sortie de commande qui porte peut-être un secret.
func maskSecrets(_ line: String) -> String {
    let range = NSRange(location: 0, length: line.utf16.count)
    let patterns = secretRules.map { $0.regex } + [urlCredential]
    var sensitive = patterns.contains { $0.firstMatch(in: line, options: [], range: range) != nil }
    if !sensitive && line.contains("\"") { sensitive = sensitiveName.firstMatch(in: line, options: [], range: range) != nil }
    return sensitive ? "(ligne masquée)" : line
}

/// `muted` : constats high masqués par « audit:ignore », à lister pour relecture.
func scan(text: String, relativePath: String, rules: [Rule], literalUnwrapCalls: Set<String> = [], testContext: String = "",
          precise: Bool = syntaxAvailable)
    -> (findings: [Finding], suppressed: Int, lines: Int, allowed: Int, muted: [Finding], skippedBlocks: Int) {
    let raw = splitLines(text)
    let cleaned = sanitize(text)
    let total = min(raw.count, cleaned.code.count, cleaned.bare.count)
    let inTests = isTestPath(testContext + relativePath)

    var findings: [Finding] = []
    var muted: [Finding] = []
    var suppressed = 0
    var allowed = 0
    var skippedBlocks = 0   // blocs trop longs pour les contrôles multi-lignes

    // Une ligne qui contient un secret est masquée dans TOUS les constats, pas seulement dans celui du secret.
    let redactors = rules.filter { $0.redact }
    var sensitiveCache: [Int: Bool] = [:]
    func isSensitive(_ index: Int) -> Bool {
        if let known = sensitiveCache[index] { return known }
        func matches(_ regex: NSRegularExpression, _ target: String) -> Bool {
            return regex.firstMatch(in: target, options: [], range: NSRange(location: 0, length: target.utf16.count)) != nil
        }
        let hasValue = raw[index].contains("\"") || !cleaned.comments[index].isEmpty
        let found = redactors.contains { matches($0.regex, $0.scope == .raw ? raw[index] : cleaned.code[index]) }
            || matches(urlCredential, raw[index]) || (hasValue && matches(sensitiveName, raw[index]))
        sensitiveCache[index] = found
        return found
    }
    // Empreinte sans les espaces de mise en forme. Ligne sensible : on empreinte la version sans contenu de chaînes,
    // pour qu'un fichier de référence ne permette jamais de retrouver un secret par essais.
    // Empreinte et extraits sont calculés une fois par ligne : une ligne géante porte des milliers de constats.
    var hashCache: [Int: String] = [:]
    var excerptCache: [Int: String] = [:]
    func lineHash(_ index: Int) -> String {
        if let known = hashCache[index] { return known }
        // (Les espaces d'une ligne sensible sont gardés : ils reflètent la longueur de la valeur.)
        let normalized = isSensitive(index) ? cleaned.bare[index].trimmingCharacters(in: .whitespaces)
            : raw[index].split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let hash = fnv1a64(Data(normalized.utf8))
        hashCache[index] = hash
        return hash
    }
    /// Seules les règles qui portent sur le contenu d'une chaîne ou d'un commentaire le citent ; les autres
    /// voient « … », pour qu'un secret non reconnu ne soit jamais recopié.
    func excerpt(_ index: Int, _ scope: Scope = .bare) -> String {
        if isSensitive(index) { return "(valeur masquée)" }
        let key = scope == .bare ? 2 * index : 2 * index + 1
        if let known = excerptCache[key] { return known }
        var line = (scope == .bare ? cleaned.bare[index] : raw[index]).trimmingCharacters(in: .whitespaces)
        if scope == .bare {
            line = line.replacingOccurrences(of: #"(?<=")\s+(?=")|(?<=")\s{2,}|\s{2,}(?=")"#, with: "…", options: .regularExpression)
        }
        if line.count > 160 { line = String(line.prefix(160)) + "…" }
        excerptCache[key] = line
        return line
    }

    let exact: [String: [Int: [Int]]]? = precise ? syntaxLocations(text, lines: raw) : nil

    for i in 0..<total {
        let rawBytes = Array(raw[i].utf8)
        let codeBytes = Array(cleaned.code[i].utf8)
        let bareBytes = Array(cleaned.bare[i].utf8)
        for rule in rules where !rule.wholeText {
            let located = exact?[rule.id]   // nil : règle traitée par expression régulière
            if located != nil && located?[i] == nil { continue }
            if located == nil && !rule.needles.isEmpty {
                let bytes = rule.scope == .raw ? rawBytes : (rule.scope == .code ? codeBytes : bareBytes)
                if !containsAny(bytes, rule.needles) { continue }
            }
            let target: String
            switch rule.scope {
            case .raw: target = raw[i]
            case .code: target = cleaned.code[i]
            case .bare: target = cleaned.bare[i]
            }
            if located == nil && target.isEmpty { continue }

            let ns = NSString(string: target)
            var columns: [Int] = located?[i] ?? []
            if located == nil {
                for match in rule.regex.matches(in: target, options: [], range: NSRange(location: 0, length: ns.length)) {
                    let column = match.range.location
                    if rule.id == "force-unwrap" {
                        let start = max(0, column - 8)   // assez pour reconnaître « try » ou « as »
                        let word = trailingWord(ns.substring(with: NSRange(location: start, length: column - start)))
                        if word == "try" || word == "as" { continue }   // déjà couvert par force-try / force-cast
                    }
                    columns.append(column)
                }
            }
            for column in columns {
                if rule.id == "force-unwrap" && !literalUnwrapCalls.isEmpty
                    && isAllowedLiteralUnwrap(code: cleaned.code[i], bare: cleaned.bare[i], bang: column, allowed: literalUnwrapCalls) {
                    allowed += 1
                    continue
                }
                var severity = rule.severity
                if rule.lowerInTests && inTests { severity = severity.lowered }
                let finding = Finding(rule: rule.id, severity: severity, file: relativePath,
                                      line: i + 1, column: column + 1,
                                      message: rule.message, hint: rule.hint,
                                      excerpt: excerpt(i, rule.scope), inTests: inTests, contentHash: lineHash(i))
                if isSuppressed(comments: cleaned.comments, code: cleaned.code, index: i, ruleId: rule.id) {
                    suppressed += 1
                    if rule.severity == .high { muted.append(finding) }
                } else {
                    findings.append(finding)
                }
            }
        }
    }

    // Règles sur le texte entier : la position du constat est celle du début du motif.
    let joined = cleaned.bare[0..<total].joined(separator: "\n")
    let nsJoined = NSString(string: joined)
    var lineStarts: [Int] = []
    var offset = 0
    for i in 0..<total {
        lineStarts.append(offset)
        offset += cleaned.bare[i].utf16.count + 1
    }
    for rule in rules where rule.wholeText {
        var places: [(line: Int, column: Int)] = []
        if let located = exact?[rule.id] {
            places = located.keys.sorted().flatMap { line in (located[line] ?? []).map { (line, $0) } }
        } else {
            var line = 0
            for match in rule.regex.matches(in: joined, options: [], range: NSRange(location: 0, length: nsJoined.length)) {
                while line + 1 < total && lineStarts[line + 1] <= match.range.location { line += 1 }
                places.append((line, match.range.location - lineStarts[line]))
            }
        }
        for (i, column) in places where i < total {
            if isSuppressed(comments: cleaned.comments, code: cleaned.code, index: i, ruleId: rule.id) {
                suppressed += 1
                continue
            }
            var severity = rule.severity
            if rule.lowerInTests && inTests { severity = severity.lowered }
            findings.append(Finding(rule: rule.id, severity: severity, file: relativePath,
                                    line: i + 1, column: column + 1,
                                    message: rule.message, hint: rule.hint,
                                    excerpt: excerpt(i), inTests: inTests, contentHash: lineHash(i)))
        }
    }

    func addPiste(_ rule: String, _ severity: Severity, line index: Int, message: String, hint: String) {
        if isSuppressed(comments: cleaned.comments, code: cleaned.code, index: index, ruleId: rule) {
            suppressed += 1
            return
        }
        findings.append(Finding(rule: rule, severity: severity, file: relativePath, line: index + 1, column: 1,
                                message: message, hint: hint,
                                excerpt: excerpt(index), inTests: inTests, contentHash: lineHash(index)))
    }

    // Contrôle sur plusieurs lignes : attente de fin de processus avant lecture du pipe.
    for i in 0..<total where cleaned.bare[i].contains("waitUntilExit") {
        let window = cleaned.bare[max(0, i - 40)..<i]
        let hasPipe = window.contains { $0.contains("Pipe()") }
        let hasRead = window.contains {
            $0.contains("readDataToEndOfFile") || $0.contains("readToEnd") ||
            $0.contains("availableData") || $0.contains("readabilityHandler")
        }
        if hasPipe && !hasRead {
            addPiste("pipe-wait-order", .medium, line: i,
                     message: "waitUntilExit() sans lecture préalable du pipe : blocage possible dès ~64 Ko de sortie.",
                     hint: "Lire le pipe (readDataToEndOfFile) AVANT waitUntilExit(), ou utiliser readabilityHandler.")
        }
    }

    // Contrôles sur plusieurs lignes : tests sans assertion et mutation d'état dans une fermeture concurrente.
    let bare = cleaned.bare

    if inTests {
        for i in 0..<total {
            let line = bare[i]
            let ns = NSString(string: line)
            guard let m = funcRegex.firstMatch(in: line, options: [], range: NSRange(location: 0, length: ns.length)) else { continue }
            let name = ns.substring(with: m.range(at: 1))
            let params = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let hasTestAttribute = line.contains("@Test") || (i > 0 && bare[i - 1].contains("@Test"))
            guard params.isEmpty, name.hasPrefix("test") || hasTestAttribute else { continue }
            let afterSignature = ns.substring(from: m.range.location + m.range.length)
            var cut = false
            guard let block = blockRange(bare, from: i, firstLineText: afterSignature, openWithin: 2, tooLong: &cut) else {
                if cut { skippedBlocks += 1 }
                continue
            }
            var pieces: [String] = []
            for j in block.open...block.close { pieces.append(j == i ? afterSignature : bare[j]) }
            let body = pieces.joined(separator: "\n")
            let bodyRange = NSRange(location: 0, length: NSString(string: body).length)
            let hasAssertion = assertion.firstMatch(in: body, options: [], range: bodyRange) != nil
            let throwingSmokeTest = line.contains("throws") && body.range(of: #"\btry\b"#, options: .regularExpression) != nil
            if !hasAssertion && !throwingSmokeTest {
                let nameRange = NSRange(location: 0, length: NSString(string: name).length)
                let declaresSurvival = survivalName.firstMatch(in: name, options: [], range: nameRange) != nil
                let promisesMore = promiseName.firstMatch(in: name, options: [], range: nameRange) != nil
                if declaresSurvival && !promisesMore {
                    addPiste("test-without-assertion", .low, line: i,
                             message: "Test de survie sans assertion : il ne peut échouer qu'en plantant (son nom déclare cette intention).",
                             hint: "Légitime si le plantage est bien le critère ; sinon ajouter une assertion sur le résultat. À confirmer en relisant le test.")
                } else {
                    addPiste("test-without-assertion", .medium, line: i,
                             message: "Test sans aucune assertion : il ne peut pas échouer, donc il ne protège rien.",
                             hint: "Ajouter une assertion sur le résultat (XCTAssert…/#expect) ; sinon supprimer ou documenter qu'il vérifie seulement l'absence d'erreur.")
                }
            }
        }
    }

    var flaggedLines = Set<Int>()

    for i in 0..<total {
        let line = bare[i]
        let ns = NSString(string: line)
        for entry in concurrentEntry.matches(in: line, options: [], range: NSRange(location: 0, length: ns.length)) {
            let afterEntry = ns.substring(from: entry.range.location + entry.range.length)
            var cut = false
            guard let block = blockRange(bare, from: i, firstLineText: afterEntry, openWithin: 0, tooLong: &cut) else {
                if cut { skippedBlocks += 1 }
                continue
            }
            var pieces: [String] = []
            for j in block.open...block.close { pieces.append(j == i ? afterEntry : bare[j]) }
            let body = pieces.joined(separator: "\n")
            let nsBody = NSString(string: body)
            let bodyRange = NSRange(location: 0, length: nsBody.length)
            if guarded.firstMatch(in: body, options: [], range: bodyRange) != nil { continue }

            // Noms locaux à la fermeture : déclarations internes et paramètres (hors liste de capture).
            var locals = Set<String>(["_", "in"])
            for d in declaration.matches(in: body, options: [], range: bodyRange) {
                locals.insert(nsBody.substring(with: d.range(at: 1)))
            }
            let probe = pieces[0] + " "
            if let brace = probe.firstIndex(of: "{"), let inRange = probe.range(of: " in ", range: brace..<probe.endIndex) {
                var header = String(probe[brace..<inRange.lowerBound])
                if let open = header.firstIndex(of: "["), let close = header.firstIndex(of: "]"), open < close {
                    header.removeSubrange(open...close)
                }
                for word in header.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }) {
                    locals.insert(String(word))
                }
            }
            locals.remove("self")

            for j in block.open...block.close {
                if flaggedLines.contains(j) { continue }
                let text = (j == i) ? afterEntry : bare[j]
                let nsText = NSString(string: text)
                for hit in mutation.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length)) {
                    let base = nsText.substring(with: hit.range(at: 1))
                    if locals.contains(base) { continue }
                    flaggedLines.insert(j)
                    addPiste("racy-shared-mutation", .medium, line: j,
                             message: "Mutation d'un état capturé dans une fermeture exécutée en parallèle : course de données possible.",
                             hint: "Protéger l'état (actor, verrou, file série) ou ne rien partager ; confirmer avec le Thread Sanitizer (--sanitize thread).")
                    break
                }
            }
        }
    }

    if total > 1000 && isSuppressed(comments: cleaned.comments, code: cleaned.code, index: 0, ruleId: "long-file") {
        suppressed += 1
    } else if total > 1000 {
        findings.append(Finding(rule: "long-file", severity: .info, file: relativePath, line: 1, column: 1,
                                message: "Fichier de \(total) lignes.",
                                hint: "Envisager un découpage ; relire par morceaux.",
                                excerpt: "", inTests: inTests, contentHash: "long-file"))
    }
    return (findings, suppressed, total, allowed, muted, skippedBlocks)
}

// MARK: - Rendu texte

func renderText(_ report: Report) -> String {
    var out: [String] = []
    out.append("audit-helper — \(report.root)")
    out.append("Fichiers analysés : \(report.scannedFiles) (\(report.scannedLines) lignes) — constats : \(report.totalFindings) (affichés : \(report.findingsShown)), masqués (audit:ignore) : \(report.suppressed)")
    out.append("Par sévérité : high=\(report.bySeverity["high"] ?? 0) medium=\(report.bySeverity["medium"] ?? 0) low=\(report.bySeverity["low"] ?? 0) info=\(report.bySeverity["info"] ?? 0)")
    if let incremental = report.incremental {
        out.append("\(incremental) Fichiers ignorés : \(report.skippedUnchanged).")
    }
    out.append("")
    for f in report.findings {
        var marker = (f.outsideChangedLines == true) ? "  [ligne inchangée]" : ""
        if f.baselineState == "unchanged" { marker += "  [connu]" }
        out.append("[\(f.severity.rawValue.uppercased())] \(f.file):\(f.line):\(f.column)  \(f.rule) — \(f.message)\(marker)")
        if !f.excerpt.isEmpty { out.append("    > \(f.excerpt)") }
        out.append("    ↳ \(f.hint)")
    }
    if let dropped = report.filteredFindings, let bySeverity = report.filteredBySeverity {
        let total = bySeverity.values.reduce(0, +)
        out.append("")
        out.append("Écartés par le filtre par ligne (lignes inchangées, non critiques) : \(total) — liste plafonnée à \(dropped.count)")
        for f in dropped { out.append("  [\(f.severity.rawValue)] \(f.file):\(f.line)  \(f.rule)") }
    }
    if !report.commands.isEmpty {
        out.append("")
        out.append("Commandes exécutées :")
        for c in report.commands {
            let status = c.timedOut ? "DÉLAI DÉPASSÉ" : (c.exitCode == 0 ? "OK" : "ÉCHEC (code \(c.exitCode))")
            out.append("  $ \(c.command) → \(status) en \(String(format: "%.1f", c.durationSeconds)) s")
            if c.exitCode != 0 || c.timedOut {
                if let failures = c.failureLines {
                    out.append("      Échecs relevés :")
                    for line in failures { out.append("        \(line)") }
                    out.append("      Fin de la sortie :")
                }
                for line in c.outputTail.split(separator: "\n", omittingEmptySubsequences: false).suffix(40) {
                    out.append("      \(line)")
                }
            }
        }
    }
    if let muted = report.suppressedHigh {
        out.append("")
        out.append("Constats high masqués par « audit:ignore » (à relire) :")
        for entry in muted { out.append("  masqué : \(entry)") }
    }
    if let skippedPaths = report.skippedPaths {
        out.append("")
        out.append("Non analysés :")
        for entry in skippedPaths { out.append("  \(entry)") }
    }
    if !report.unreadableFiles.isEmpty {
        out.append("")
        out.append("Fichiers illisibles (non analysés) : \(report.unreadableFiles.joined(separator: ", "))")
    }
    if !report.notes.isEmpty {
        out.append("")
        out.append("Notes :")
        for n in report.notes { out.append("  - \(n)") }
    }
    out.append("")
    out.append("Limites :")
    for l in report.limitations { out.append("  - \(l)") }
    return out.joined(separator: "\n")
}

// MARK: - Aides : collecte, chemins, incrémental, auto-test

struct Manifest: Codable {
    var version: Int
    var files: [String: String]
    var engine: String? = nil   // version du script (et empreinte de la configuration) qui a produit le manifeste
}

/// Élément qui aurait dû être lu et ne l'a pas été.
struct SkippedPath {
    let path: String
    let reason: String
}

/// Fichiers .swift à analyser. Un lien n'est jamais suivi hors de la racine `rootURL` (déjà canonique).
func collectSwiftFiles(rootURL: URL, isDirectory: Bool) -> (files: [URL], skipped: [SkippedPath]) {
    guard isDirectory else {
        // Un tube nommé ou un fichier spécial ferait attendre la lecture indéfiniment.
        let regular = (try? rootURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        return regular ? ([rootURL], []) : ([], [SkippedPath(path: rootURL.lastPathComponent, reason: "fichier spécial")])
    }
    var files: [URL] = []
    var skipped: [SkippedPath] = []
    let root = canonicalPath(rootURL.path)
    let ignored: Set<String> = [".build", ".git", ".swiftpm", "Pods", "Carthage", "DerivedData", "node_modules", "SourcePackages"]
    let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
    func skip(_ url: URL, _ reason: String) {
        skipped.append(SkippedPath(path: relativePath(of: url, root: root), reason: reason))
    }
    let enumerator = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys, options: [],
                                                    errorHandler: { url, _ in skip(url, "illisible"); return true })
    while let url = enumerator?.nextObject() as? URL {
        let values = try? url.resourceValues(forKeys: Set(keys))
        if values?.isDirectory == true {
            if ignored.contains(url.lastPathComponent) { enumerator?.skipDescendants() }
            continue
        }
        let isSwift = url.pathExtension == "swift"
        if values?.isSymbolicLink == true {
            if ignored.contains(url.lastPathComponent) { continue }
            let target = canonicalPath(url.path)
            var targetIsDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: target, isDirectory: &targetIsDirectory)
            let inside = target == root || target.hasPrefix(root + "/")
            if exists && targetIsDirectory.boolValue {
                if !inside { skip(url, "lien vers un dossier hors du périmètre") }
            } else if isSwift {
                if !exists { skip(url, "lien cassé") }
                else if !inside { skip(url, "lien vers un fichier hors du périmètre") }
                else { files.append(url) }
            }
            continue
        }
        if !isSwift { continue }
        if values?.isRegularFile == true { files.append(url) } else { skip(url, "fichier spécial") }
    }
    files.sort { $0.path < $1.path }
    return (files, skipped)
}

/// Chemin de `directory` depuis la racine de son projet (premier parent avec Package.swift, .git ou un projet Xcode),
/// suivi de « / » : permet de reconnaître les tests quand la cible est dans le dossier Tests.
/// Sans racine trouvée sous le dossier personnel : "", car supposer des tests abaisserait des sévérités à tort.
func projectContext(of directory: String) -> String {
    var parts: [String] = []
    var current = URL(fileURLWithPath: directory)
    let home = canonicalPath(NSHomeDirectory())
    while current.path != "/" && canonicalPath(current.path) != home {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: current.path)) ?? []
        if items.contains(where: { $0 == "Package.swift" || $0 == ".git" || $0.hasSuffix(".xcodeproj") }) {
            return parts.isEmpty ? "" : parts.joined(separator: "/") + "/"
        }
        parts.insert(current.lastPathComponent, at: 0)
        current.deleteLastPathComponent()
    }
    return ""
}

/// Refuse d'écraser un fichier qui n'est pas du type écrit : une faute de frappe ne doit pas détruire un source.
func requireOwnFile<T: Decodable>(_ path: String, as type: T.Type, flag: String) {
    guard FileManager.default.fileExists(atPath: path) else { return }
    if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
       data.isEmpty || (try? JSONDecoder().decode(type, from: data)) != nil { return }
    fail("\(flag) : \(path) existe et n'est pas un fichier écrit par cette option ; rien n'a été modifié.")
}

/// Chemin canonique (liens symboliques résolus par realpath). Les chemins de la racine ET de chaque fichier passent par la même fonction,
/// sinon « /var/… » et « /private/var/… » (même dossier sur macOS) ne se reconnaissent pas et --changed-since n'analyse aucun fichier.
func canonicalPath(_ path: String) -> String {
    guard let resolved = realpath(path, nil) else { return URL(fileURLWithPath: path).standardizedFileURL.path }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// Chemin canonique d'un fichier : dossier parent résolu, nom conservé (un fichier qui est lui-même un lien garde sa place dans le projet).
func canonicalFilePath(_ url: URL) -> String {
    let parent = canonicalPath(url.deletingLastPathComponent().path)
    return parent == "/" ? "/" + url.lastPathComponent : parent + "/" + url.lastPathComponent
}

/// Chemin relatif à la racine `root` (qui doit déjà être canonique, voir canonicalPath).
func relativePath(of url: URL, root: String) -> String {
    let full = canonicalFilePath(url)
    let prefix = root.hasSuffix("/") ? root : root + "/"
    if full.hasPrefix(prefix) { return String(full.dropFirst(prefix.count)) }
    if full == root { return url.lastPathComponent }
    return full
}

/// Empreinte FNV-1a 64 bits : sert uniquement à détecter un changement de contenu (pas cryptographique).
func fnv1a64(_ data: Data) -> String {
    var hash: UInt64 = 0xcbf29ce484222325
    for byte in data {
        hash ^= UInt64(byte)
        hash = hash &* 0x100000001b3
    }
    return String(hash, radix: 16)
}

/// Neutralise ce qu'une configuration git (dépôt non fiable ou outil de l'utilisateur) peut lancer pendant la lecture.
let gitSafeOptions = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "core.quotepath=off"]
let gitSafeDiff = ["--no-ext-diff", "--no-textconv", "--no-color", "--ignore-submodules=all"]

/// Environnement des commandes git : les filtres (clean, smudge, process) et les hooks déclarés par une configuration sont
/// désactivés, et aucun protocole distant ni téléchargement à la demande n'est permis.
/// Les clés passent par GIT_CONFIG_KEY_n : « -c clé=valeur » couperait un nom contenant « = ».
/// Renvoie nil si la configuration ne peut pas être lue : mieux vaut ne rien lancer.
func gitEnvironment(root: String, timeout: Double) -> [String: String]? {
    var environment = ProcessInfo.processInfo.environment
    environment["GIT_ALLOW_PROTOCOL"] = ""
    environment["GIT_NO_LAZY_FETCH"] = "1"
    environment["GIT_OPTIONAL_LOCKS"] = "0"   // lecture seule : l'index n'est pas réécrit
    let listing = runRaw("git", ["config", "--includes", "--name-only", "-z", "--get-regexp", #"^(filter|hook)\."#],
                         cwd: root, timeout: timeout, mergeStderr: false, environment: environment)
    guard listing.exitCode == 0 || listing.exitCode == 1 else { return nil }   // 1 : aucune clé

    var overrides: [String: String] = [:]
    for key in listing.output.split(separator: "\0").map(String.init) {
        guard let first = key.firstIndex(of: "."), let last = key.lastIndex(of: "."), first < last else { continue }
        let section = String(key[..<last])
        if key.hasPrefix("filter.") {
            for name in ["clean", "smudge", "process"] { overrides[section + "." + name] = "" }
            overrides[section + ".required"] = "false"
        } else {
            overrides[section + ".enabled"] = "false"
        }
    }
    var count = Int(environment["GIT_CONFIG_COUNT"] ?? "") ?? 0
    for (key, value) in overrides {
        environment["GIT_CONFIG_KEY_\(count)"] = key
        environment["GIT_CONFIG_VALUE_\(count)"] = value
        count += 1
    }
    environment["GIT_CONFIG_COUNT"] = String(count)
    return environment
}

/// Lance git en lecture seule dans `root`, sorties séparées.
func runGit(_ arguments: [String], root: String, timeout: Double) -> RawResult {
    guard let environment = gitEnvironment(root: root, timeout: timeout) else {
        return RawResult(label: "git config", exitCode: -1, timedOut: false, duration: 0, output: "",
                         errorOutput: "configuration git illisible : aucune commande git lancée.")
    }
    return runRaw("git", gitSafeOptions + arguments, cwd: root, timeout: timeout, mergeStderr: false, environment: environment)
}

func gitChangedFiles(root: String, ref: String, timeout: Double) -> (files: Set<String>, error: String?) {
    let diff = runGit(["diff"] + gitSafeDiff + ["--name-only", "-z", "--relative", ref, "--", "."], root: root, timeout: timeout)
    guard diff.exitCode == 0 else {
        return ([], "git diff a échoué (dépôt git ? référence valide ?) : \(String(diff.errorOutput.suffix(300)))")
    }
    let untracked = runGit(["ls-files", "--others", "--exclude-standard", "-z"], root: root, timeout: timeout)
    guard untracked.exitCode == 0 else {
        return ([], "git ls-files a échoué, les fichiers non suivis seraient oubliés : \(String(untracked.errorOutput.suffix(300)))")
    }
    var names = Set<String>()
    let combined = diff.output + "\0" + untracked.output
    for chunk in combined.split(separator: "\0") { names.insert(String(chunk)) }
    return (names, nil)
}

/// État git d'un dossier sans rien exécuter de ce que le dépôt déclare : à utiliser à la place de « git status ».
func printGitState(root: String, timeout: Double) -> Int32 {
    // Les dépôts imbriqués ou liés comptent aussi, même quand le dossier lui-même n'est pas un dépôt.
    let own = riskyGitSettings(in: root, timeout: timeout)
    let top = runRaw("git", ["rev-parse", "--show-toplevel"], cwd: root, timeout: timeout, mergeStderr: false)
        .output.trimmingCharacters(in: .whitespacesAndNewlines)
    for other in riskyRepositories(root: root, timeout: timeout) {
        let itsTop = runRaw("git", ["rev-parse", "--show-toplevel"], cwd: other.folder, timeout: timeout, mergeStderr: false)
            .output.trimmingCharacters(in: .whitespacesAndNewlines)
        if other.folder == root || (!top.isEmpty && itsTop == top) { continue }
        print("ATTENTION : dépôt imbriqué ou lié à risque : \(other.folder) : \(other.settings.joined(separator: ", "))")
    }
    let head = runGit(["rev-parse", "--short", "HEAD"], root: root, timeout: timeout)
    guard head.exitCode == 0 else {
        print("Pas un dépôt git lisible (ou sans commit) : \(head.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))")
        return 1
    }
    let branch = runGit(["rev-parse", "--abbrev-ref", "HEAD"], root: root, timeout: timeout)
    let status = runGit(["status", "--porcelain=v1", "--ignore-submodules=all"], root: root, timeout: timeout)
    guard status.exitCode == 0 else {
        print("git status impossible : \(status.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines))")
        return 1
    }
    print("Commit : \(head.output.trimmingCharacters(in: .whitespacesAndNewlines))")
    print("Branche : \(branch.output.trimmingCharacters(in: .whitespacesAndNewlines))")
    if !own.isEmpty {
        print("ATTENTION : la configuration de ce dépôt déclare des clés capables d'exécuter du code (neutralisées ici) :")
        for key in own { print("  \(key)") }
    }
    let changes = splitLines(status.output).filter { !$0.isEmpty }
    print(changes.isEmpty ? "Aucune modification non commitée." : "Modifications non commitées : \(changes.count)")
    for line in changes.prefix(100) { print("  \(line)") }
    return 0
}

// MARK: - git lancé par les outils de build

// SwiftPM et Xcode appellent git d'eux-mêmes (« git status » sur les paquets locaux) : ce qu'une configuration déclare
// s'exécuterait pendant les tests. Deux protections : des variables héritées par tout git lancé ensuite, calculées sur
// les dépôts connus d'avance, et un « git » placé en tête du PATH qui revérifie le dépôt visé à chaque appel.

/// Clés de configuration qui font exécuter une commande à git, et la valeur INERTE qui les remplace pendant les tests
/// (une valeur vide ferait échouer git, sauf pour « credential.helper » où elle vide la liste). Table UNIQUE : elle sert à
/// la détection (--git-state), aux variables héritées par xcodebuild et au faux « git » (qui en reçoit le motif et les cas).
/// `pattern` : expression de « git config --get-regexp » ; `glob` : le même ensemble pour « case » en sh ; `value` : valeur inerte.
let inertGitKeys: [(pattern: String, glob: String, value: String)] = [
    (#"^diff\.external$|^diff\..*\.command$"#, "diff.external|diff.*.command", "true"),
    (#"^diff\..*\.textconv$"#, "diff.*.textconv", "cat"),
    (#"^gpg\.(.*\.)?program$"#, "gpg.program|gpg.*.program", "false"),                  // git log --show-signature, verify-commit
    (#"^core\.(sshcommand|askpass|gitproxy)$"#, "core.sshcommand|core.askpass|core.gitproxy", "false"),
    (#"^credential\.(.*\.)?helper$"#, "credential.helper|credential.*.helper", ""),
    (#"^(core\.pager|pager\..*)$"#, "core.pager|pager.*", "cat"),
    (#"^(core|sequence)\.editor$"#, "core.editor|sequence.editor", "true"),
    (#"^merge\..*\.driver$"#, "merge.*.driver", "false"),
    (#"^(difftool|mergetool)\..*\.(cmd|path)$"#, "difftool.*.cmd|difftool.*.path|mergetool.*.cmd|mergetool.*.path", "false"),
    (#"^submodule\..*\.update$"#, "submodule.*.update", "none"),
    (#"^protocol\.ext\.allow$"#, "protocol.ext.allow", "never")
]

/// Valeur inerte d'une clé de la table ; nil si la clé n'en fait pas partie.
func inertValue(forKey key: String) -> String? {
    for entry in inertGitKeys {
        guard let regex = try? NSRegularExpression(pattern: entry.pattern) else { continue }
        if regex.firstMatch(in: key, options: [], range: NSRange(location: 0, length: key.utf16.count)) != nil { return entry.value }
    }
    return nil
}

/// Clés d'une configuration de dépôt capables d'exécuter du code.
let riskyKeyPattern = #"^(filter|hook|include|includeif)\.|fsmonitor|hookspath|textconv|external|\.command$|"#
    + inertGitKeys.map { $0.pattern }.joined(separator: "|")
/// Hooks que git peut lancer en simple lecture.
let readHook = "hooks/post-index-change"

/// Clés à risque et hook du dépôt qui contient `folder` (la configuration de l'utilisateur n'est pas en cause).
func riskyGitSettings(in folder: String, timeout: Double) -> [String] {
    let listing = runRaw("git", ["config", "--includes", "--show-scope", "--name-only", "--get-regexp", riskyKeyPattern],
                         cwd: folder, timeout: timeout, mergeStderr: false)
    var found = Set<String>()
    for line in splitLines(listing.output) {
        let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
        if parts.count == 2 && (parts[0] == "local" || parts[0] == "worktree") { found.insert(parts[1]) }
    }
    let hook = runRaw("git", ["rev-parse", "--git-path", readHook], cwd: folder, timeout: timeout, mergeStderr: false)
    let path = hook.output.trimmingCharacters(in: .whitespacesAndNewlines)
    if hook.exitCode == 0, !path.isEmpty,
       FileManager.default.isExecutableFile(atPath: path.hasPrefix("/") ? path : folder + "/" + path) {
        found.insert(readHook)
    }
    return found.sorted()
}

/// Le projet, les dépôts qu'il contient (.build compris : une archive peut en apporter) et les paquets locaux ou projets
/// désignés en clair par Package.swift, un projet ou un espace de travail Xcode.
func gitFolders(root: String) -> [String] {
    let reference = rx(#"(?:\bpath:\s*"|\brelativePath\s*=\s*"?|\blocation\s*=\s*"(?:group|container):)([^";\n]+)"#)
    let fm = FileManager.default
    var queue = [root], scanned: [String] = [], folders = [root]
    while let folder = queue.popLast() {
        if scanned.contains(where: { folder == $0 || folder.hasPrefix($0 + "/") }) { continue }
        scanned.append(folder)
        folders.append(folder)
        guard let walker = fm.enumerator(atPath: folder) else { continue }
        while let relative = walker.nextObject() as? String {
            let path = folder + "/" + relative
            let name = (relative as NSString).lastPathComponent
            if name == ".git" {
                walker.skipDescendants()
                folders.append((path as NSString).deletingLastPathComponent)
                continue
            }
            guard name == "Package.swift" || name == "project.pbxproj" || name == "contents.xcworkspacedata",
                  let text = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            var base = (path as NSString).deletingLastPathComponent
            if name != "Package.swift" { base = (base as NSString).deletingLastPathComponent }
            for match in reference.matches(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count)) {
                guard let range = Range(match.range(at: 1), in: text) else { continue }
                let value = String(text[range])
                let target = canonicalPath(value.hasPrefix("/") ? value : base + "/" + value)
                // Seuls un paquet ou un projet sont parcourus : « path: "/" » ne doit pas faire parcourir le disque.
                if target.hasSuffix(".xcodeproj") || fm.fileExists(atPath: target + "/Package.swift") { queue.append(target) }
            }
        }
    }
    var seen = Set<String>()
    return folders.filter { seen.insert($0).inserted }
}

/// Dépôts à risque parmi ceux que le build peut faire lire à git.
func riskyRepositories(root: String, timeout: Double) -> [(folder: String, settings: [String])] {
    return gitFolders(root: root).compactMap { folder in
        let settings = riskyGitSettings(in: folder, timeout: timeout)
        return settings.isEmpty ? nil : (folder, settings)
    }
}

/// Le faux « git » : « @GIT@ » est remplacé par le chemin du vrai.
let gitGuardScript = #"""
#!/bin/sh
# Placé par audit-helper pendant les tests : neutralise ce que le dépôt visé peut faire exécuter, puis lance le vrai git.
real=@GIT@
dir=.; repo=; wanted=; position=0; subcommand=; subposition=0
for a in "$@"; do
    position=$((position + 1))
    case $wanted in
        -C) case $a in /*) dir=$a ;; *) dir=$dir/$a ;; esac; wanted=; continue ;;
        --git-dir) repo=$a; wanted=; continue ;;
        ?*) wanted=; continue ;;
    esac
    case $a in
        -C|-c|--git-dir|--work-tree|--namespace|--config-env) wanted=$a ;;
        --git-dir=*) repo=${a#--git-dir=} ;;
        -*) ;;
        *) subcommand=$a; subposition=$position; break ;;
    esac
done
unset GIT_EXTERNAL_DIFF
ask() { (cd "$dir" 2>/dev/null && "$real" ${repo:+"--git-dir=$repo"} "$@" 2>/dev/null); }
keys=$(ask config --includes --show-scope --name-only --get-regexp '^(filter|hook)\.|^core\.(fsmonitor|hookspath)$|@KEYS@' |
       awk -F '\t' '$1 == "local" || $1 == "worktree" { print $2 }')
hook=$(ask rev-parse --git-path hooks/post-index-change)
case $hook in ''|/*) ;; *) hook=$dir/$hook ;; esac
if [ -n "$keys" ] || { [ -f "$hook" ] && [ -x "$hook" ]; }; then
    n=${GIT_CONFIG_COUNT:-0}
    put() { export "GIT_CONFIG_KEY_$n=$1" "GIT_CONFIG_VALUE_$n=$2"; n=$((n + 1)); }
    put core.fsmonitor false
    put core.hooksPath /dev/null
    while IFS= read -r key; do
        case $key in
            filter.*) name=${key%.*}; put "$name.clean" ''; put "$name.smudge" ''; put "$name.process" ''; put "$name.required" false ;;
            hook.*) put "${key%.*}.enabled" false ;;
@CASES@
        esac
    done <<END
$keys
END
    export GIT_CONFIG_COUNT="$n"
    # Une valeur vide ferait échouer git : on pose des commandes inertes, et on interdit aussi ces mécanismes en option.
    case $subcommand in
        diff|log|show|whatchanged|format-patch)
            total=$#; i=0
            for a in "$@"; do
                i=$((i + 1)); set -- "$@" "$a"
                [ "$i" -eq "$subposition" ] && set -- "$@" --no-ext-diff --no-textconv
            done
            shift "$total" ;;
    esac
fi
exec "$real" "$@"
"""#

/// Environnement des outils de build. `folder` reçoit le faux « git ». nil s'il ne peut pas être écrit : ne rien lancer.
func buildEnvironment(base: [String: String]?, folder: String,
                      risky: [(folder: String, settings: [String])]) -> [String: String]? {
    var environment = base ?? ProcessInfo.processInfo.environment
    var pairs: [(String, String)] = [("core.fsmonitor", "false")]      // simple accélérateur : sans effet sur les résultats
    if !risky.isEmpty { pairs.append(("core.hooksPath", "/dev/null")) }
    for key in Set(risky.flatMap { $0.settings }).sorted() {
        if let inert = inertValue(forKey: key) { pairs.append((key, inert)); continue }   // table inertGitKeys
        guard let first = key.firstIndex(of: "."), let last = key.lastIndex(of: "."), first < last else { continue }
        let section = String(key[..<last])
        if key.hasPrefix("filter.") {
            pairs += [(section + ".clean", ""), (section + ".smudge", ""), (section + ".process", ""), (section + ".required", "false")]
        } else if key.hasPrefix("hook.") {
            pairs.append((section + ".enabled", "false"))
        }
    }
    environment["GIT_EXTERNAL_DIFF"] = nil
    var count = Int(environment["GIT_CONFIG_COUNT"] ?? "") ?? 0
    for (key, value) in pairs {
        environment["GIT_CONFIG_KEY_\(count)"] = key
        environment["GIT_CONFIG_VALUE_\(count)"] = value
        count += 1
    }
    environment["GIT_CONFIG_COUNT"] = String(count)

    let path = environment["PATH"] ?? "/usr/bin:/bin"
    let fm = FileManager.default
    guard let real = path.split(separator: ":").map({ $0 + "/git" }).first(where: { fm.isExecutableFile(atPath: $0) })
    else { return environment }                                        // pas de git : rien à intercepter
    let quoted = "'" + real.replacingOccurrences(of: "'", with: "'\\''") + "'"
    let keyPattern = inertGitKeys.map { $0.pattern }.joined(separator: "|")
    let cases = inertGitKeys.map { "            \($0.glob)) put \"$key\" '\($0.value)' ;;" }.joined(separator: "\n")
    let script = gitGuardScript.replacingOccurrences(of: "@GIT@", with: quoted)
        .replacingOccurrences(of: "@KEYS@", with: keyPattern)
        .replacingOccurrences(of: "@CASES@", with: cases) + "\n"
    do {
        try script.write(toFile: folder + "/git", atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder + "/git")
    } catch {
        return nil
    }
    environment["PATH"] = folder + ":" + path
    return environment
}

// MARK: - Bac à sable pour les tests

/// Texte d'un fichier ORDINAIRE de 8 Mo au plus ; nil sinon. Ouverture sans blocage : un tube nommé ou un fichier spécial
/// nommé « x.swift » ferait attendre indéfiniment un `String(contentsOfFile:)`.
func readRegularFile(_ path: String) -> String? {
    let descriptor = open(path, O_RDONLY | O_NONBLOCK)
    guard descriptor >= 0 else { return nil }
    var info = stat()
    guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= 8_000_000 else {
        close(descriptor)
        return nil
    }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    guard let data = try? handle.readToEnd() else { return nil }
    return String(data: data, encoding: .utf8)
}

/// Fichiers qui appellent le trousseau, dépendances et paquets locaux compris. Sous le bac à sable il est illisible :
/// macOS propose alors à l'utilisateur de le RÉINITIALISER, ce qui lui ferait perdre ses mots de passe enregistrés.
/// `unread` : fichiers source que la détection n'a pas pu lire (illisibles, spéciaux ou de plus de 8 Mo) : à signaler.
func keychainUsers(root: String, timeout: Double) -> (users: [String], unread: [String]) {
    let call = rx(#"\bSecItem(Add|CopyMatching|Update|Delete)\b|\bSecKeychain|\bkSecClass|\bSecIdentity|\bSecKeyCreate|\bURLCredentialStorage\b|credential-osxkeychain|/usr/bin/security\b"#)
    var queue = [root] + gitFolders(root: root).filter { !$0.hasPrefix(root + "/") && $0 != root }
    var found: [String] = []
    var unread: [String] = []
    while let folder = queue.popLast() {
        guard let walker = FileManager.default.enumerator(atPath: folder) else { continue }
        while let relative = walker.nextObject() as? String {
            let path = folder + "/" + relative
            let name = (relative as NSString).lastPathComponent
            if name == ".build" {                    // seules les sources des dépendances comptent
                walker.skipDescendants()
                queue.append(path + "/checkouts")
                continue
            }
            guard ["swift", "m", "mm", "c"].contains((name as NSString).pathExtension) else { continue }
            let shown = path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
            guard let text = readRegularFile(path) else { unread.append(shown); continue }
            if call.firstMatch(in: text, options: [], range: NSRange(location: 0, length: text.utf16.count)) != nil { found.append(shown) }
        }
    }
    return (found.sorted(), unread.sorted())
}

struct Sandbox {
    let prefix: [String]            // commande qui enveloppe « swift »
    let swiftArguments: [String]
    let environment: [String: String]
    let temporary: String           // dossier à supprimer ensuite
    let note: String
}

/// Variables qui portent souvent un secret ou un accès (agent SSH) : retirées de l'environnement des tests.
let secretVariable = rx(#"(?i)token|secret|passw|api_?key|credential|auth|private_?key"#)

func scrubbedEnvironment() -> [String: String] {
    return ProcessInfo.processInfo.environment.filter { name, _ in
        secretVariable.firstMatch(in: name, options: [], range: NSRange(location: 0, length: name.utf16.count)) == nil
    }
}

/// Réduit ce que peut faire le code testé. Ce n'est pas une frontière de sécurité : pour du code hostile, une machine virtuelle.
/// nil si aucun bac à sable n'est disponible : mieux vaut alors ne rien exécuter.
/// `guardFolder` : dossier du faux « git » ; le profil le rend NON inscriptible, sinon le code testé pourrait le remplacer
/// (le temporaire de l'utilisateur est autorisé en écriture) puis appeler le vrai git.
func makeSandbox(root: String, guardFolder: String) -> Sandbox? {
    let home = canonicalPath(NSHomeDirectory())
    let temporary = canonicalPath(NSTemporaryDirectory()) + "/audit-helper-sandbox-" + UUID().uuidString
    var userTemp = canonicalPath(NSTemporaryDirectory())
    if userTemp.contains("/var/folders/") { userTemp = (userTemp as NSString).deletingLastPathComponent }   // « T » et « C »
    guard ![root, home, temporary, guardFolder].contains(where: { $0.contains("\"") || $0.contains("\\") }),
          FileManager.default.isExecutableFile(atPath: "/usr/bin/sandbox-exec"),
          (try? FileManager.default.createDirectory(atPath: temporary, withIntermediateDirectories: true)) != nil else { return nil }

    let protected = [".ssh", ".aws", ".gnupg", ".netrc", ".git-credentials", ".npmrc", ".docker", ".kube",
                   ".config", ".claude", ".vibe", "Library/Keychains", "Library/Cookies",
                   "Library/Safari", "Library/Application Support/BraveSoftware", "Library/Application Support/Google",
                   "Library/Application Support/Firefox"].map { "\(home)/\($0)" }
    let secrets = protected.map { "(subpath \"\($0)\")" }.joined(separator: " ")
    // Un projet rangé DANS un de ces dossiers doit pouvoir lire ses propres sources, et rien d'autre du dossier.
    let ownSources = protected.contains { root.hasPrefix($0 + "/") } ? "(allow file-read-data (subpath \"\(root)\"))" : ""
    // Dernière règle applicable gagnante : on ferme tout, on ouvre le temporaire, on referme le projet, on rouvre .build.
    let profile = """
    (version 1)
    (allow default)
    (deny network*)
    (allow network-bind (local ip "localhost:*"))
    (allow network-inbound (local ip "localhost:*"))
    (allow network-outbound (remote ip "localhost:*"))
    (deny file-write*)
    (allow file-write* (subpath "/dev") (subpath "\(userTemp)") (subpath "\(temporary)"))
    (deny file-write* (subpath "\(home)") (subpath "\(root)"))
    (allow file-write* (subpath "\(root)/.build") (literal "\(root)/Package.resolved"))
    (deny file-write* (subpath "\(guardFolder)"))
    (deny file-read-data \(secrets))
    \(ownSources)
    (deny appleevent-send)
    (deny lsopen)
    (deny process-exec (literal "/usr/bin/open") (literal "/usr/bin/osascript") (literal "/bin/launchctl") (literal "/usr/bin/security"))
    """
    return Sandbox(prefix: ["/usr/bin/sandbox-exec", "-p", profile],
                   swiftArguments: ["--disable-sandbox", "--cache-path", temporary + "/cache",
                                    "--config-path", temporary + "/config", "--security-path", temporary + "/security"],
                   environment: scrubbedEnvironment(), temporary: temporary,
                   note: "Bac à sable macOS : réseau limité à la boucle locale, écritures limitées à .build et au temporaire, secrets usuels illisibles. Un test qui écrit ailleurs échouera.")
}

struct Expectation {
    let rule: String
    let severity: String?
}

/// Lit « // expect: id1, id2:low » : une règle attendue, avec une sévérité facultative après « : ».
func parseExpectations(_ line: String) -> [Expectation] {
    guard let range = line.range(of: "// expect:") else { return [] }
    var result: [Expectation] = []
    for part in line[range.upperBound...].split(separator: ",") {
        let pieces = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let rule = pieces.first, !rule.isEmpty else { continue }
        result.append(Expectation(rule: rule, severity: pieces.count > 1 ? pieces[1] : nil))
    }
    return result
}

/// Lignes ajoutées ou modifiées par fichier, lues dans un « git diff --unified=0 --no-prefix ».
/// Le nombre de lignes de chaque bloc est suivi pour ne pas prendre une ligne ajoutée « ++ x » pour un en-tête de fichier.
/// Un fichier supprimé ou dont le chemin est protégé par des guillemets n'apparaît pas dans le résultat.
func parseChangedLines(_ diff: String) -> [String: [ClosedRange<Int>]] {
    var ranges: [String: [ClosedRange<Int>]] = [:]
    var current: String? = nil
    var skip = 0
    let hunk = rx(#"^@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@"#)
    // Découpage sur l'octet « \n » : pour Swift, « \r\n » est UN caractère, et un fichier CRLF fusionnait les lignes du diff.
    for bytes in diff.utf8.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false) {
        let line = String(decoding: bytes, as: UTF8.self)
        if skip > 0 {
            if !line.hasPrefix("\\") { skip -= 1 }
            continue
        }
        if line.hasPrefix("+++ ") {
            var path = String(line.dropFirst(4))
            while path.hasSuffix("\t") { path.removeLast() }
            if path == "/dev/null" || path.hasPrefix("\"") {
                current = nil
            } else {
                current = path
                if ranges[path] == nil { ranges[path] = [] }
            }
            continue
        }
        guard let file = current, line.hasPrefix("@@") else { continue }
        let ns = NSString(string: line)
        guard let m = hunk.firstMatch(in: line, options: [], range: NSRange(location: 0, length: ns.length)) else { continue }
        let oldCount = m.range(at: 1).location == NSNotFound ? 1 : (Int(ns.substring(with: m.range(at: 1))) ?? 1)
        let newStart = Int(ns.substring(with: m.range(at: 2))) ?? 0
        let newCount = m.range(at: 3).location == NSNotFound ? 1 : (Int(ns.substring(with: m.range(at: 3))) ?? 1)
        if newCount > 0 { ranges[file, default: []].append(newStart...(newStart + newCount - 1)) }
        skip = oldCount + newCount
    }
    return ranges
}

func gitChangedLineRanges(root: String, ref: String, timeout: Double) -> (ranges: [String: [ClosedRange<Int>]], error: String?) {
    let diff = runGit(["diff"] + gitSafeDiff + ["--unified=0", "--no-prefix", "--no-renames", "--relative", ref, "--", "."],
                      root: root, timeout: timeout)
    guard diff.exitCode == 0 else {
        return ([:], "git diff --unified=0 a échoué : \(String(diff.errorOutput.suffix(300)))")
    }
    return (parseChangedLines(diff.output), nil)
}

enum LineFilterVerdict {
    case keep           // sur une ligne modifiée, ou règle multi-lignes exemptée
    case keepOutside    // constat high sur une ligne inchangée : conservé, marqué
    case drop           // constat non critique sur une ligne inchangée : écarté et listé à part
}

/// Sort d'un constat avec le filtre par ligne : jamais d'oubli silencieux d'un constat high.
func lineFilterVerdict(rule: String, severity: Severity, line: Int, ranges: [ClosedRange<Int>], exempt: Set<String>) -> LineFilterVerdict {
    if exempt.contains(rule) || ranges.contains(where: { $0.contains(line) }) { return .keep }
    return severity == .high ? .keepOutside : .drop
}

/// Contrôle embarqué de la normalisation des chemins avec de vrais liens symboliques (cause du bug « 0 fichier analysé sous /var »).
func selfTestPaths() -> (checked: Int, problems: [String]) {
    let fm = FileManager.default
    let base = NSTemporaryDirectory() + "audit-helper-paths-" + UUID().uuidString
    defer { _ = try? fm.removeItem(atPath: base) }
    let real = base + "/real"
    let link = base + "/link"
    do {
        try fm.createDirectory(atPath: real + "/sub", withIntermediateDirectories: true)
        try "x".write(toFile: real + "/sub/File.swift", atomically: true, encoding: .utf8)
        try "y".write(toFile: base + "/outside.swift", atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(atPath: link, withDestinationPath: real)
        try fm.createSymbolicLink(atPath: real + "/Link.swift", withDestinationPath: base + "/outside.swift")
    } catch {
        return (0, ["CHEMINS  préparation impossible : \(error)"])
    }
    let cases: [(String, String, String, String)] = [
        ("racine et fichier par le lien", link, link + "/sub/File.swift", "sub/File.swift"),
        ("racine par le lien, fichier par le chemin réel", link, real + "/sub/File.swift", "sub/File.swift"),
        ("racine réelle, fichier par le lien", real, link + "/sub/File.swift", "sub/File.swift"),
        ("fichier qui est lui-même un lien : garde son nom dans le projet", real, real + "/Link.swift", "Link.swift")
    ]
    var problems: [String] = []
    for (label, root, file, expected) in cases {
        let got = relativePath(of: URL(fileURLWithPath: file), root: canonicalPath(root))
        if got != expected { problems.append("CHEMINS  \(label) : attendu « \(expected) », obtenu « \(got) »") }
    }
    return (cases.count, problems)
}

/// Contrôle embarqué du filtre par ligne : renvoie le nombre de contrôles et les écarts constatés.
func selfTestLineFilter() -> (checked: Int, problems: [String]) {
    let exempt: Set<String> = ["pipe-wait-order", "test-without-assertion", "racy-shared-mutation", "long-file", "empty-catch"]
    let ranges = [7...7, 9...12]
    let cases: [(String, Severity, Int, LineFilterVerdict, String)] = [
        ("force-unwrap", .medium, 10, .keep, "medium sur ligne modifiée"),
        ("force-unwrap", .medium, 4, .drop, "medium sur ligne inchangée"),
        ("force-try", .high, 11, .keep, "high sur ligne modifiée"),
        ("force-try", .high, 3, .keepOutside, "high sur ligne inchangée : conservé et marqué"),
        ("known-token", .high, 30, .keepOutside, "high loin de toute modification"),
        ("test-without-assertion", .medium, 4, .keep, "règle multi-lignes exemptée"),
        ("long-file", .info, 1, .keep, "long-file exempté"),
        ("debug-output", .info, 20, .drop, "info sur ligne inchangée"),
        ("force-unwrap", .medium, 8, .drop, "ligne 8 : entre deux plages")
    ]
    var problems: [String] = []
    for (rule, severity, line, expected, label) in cases {
        let got = lineFilterVerdict(rule: rule, severity: severity, line: line, ranges: ranges, exempt: exempt)
        if got != expected { problems.append("FILTRE LIGNE  \(label) : attendu \(expected), obtenu \(got)") }
    }
    return (cases.count, problems)
}

/// Contrôle embarqué du parseur de diff (sans git) : renvoie les écarts constatés.
func selfTestChangedLines() -> (checked: Int, problems: [String]) {
    let sample = [
        "diff --git A.swift A.swift",
        "--- A.swift",
        "+++ A.swift",
        "@@ -3,2 +3,4 @@ func f() {",
        "-a",
        "-b",
        "+c",
        "+++ trap",
        "+e",
        "+f",
        "@@ -10 +20 @@",
        "-x",
        "+y",
        "diff --git B.swift B.swift",
        "--- B.swift",
        "+++ B.swift",
        "@@ -10,2 +9,0 @@",
        "-p",
        "-q",
        "diff --git New.swift New.swift",
        "--- /dev/null",
        "+++ New.swift",
        "@@ -0,0 +1,3 @@",
        "+1",
        "+2",
        "+3",
        "diff --git Gone.swift Gone.swift",
        "--- Gone.swift",
        "+++ /dev/null",
        "@@ -1,2 +0,0 @@",
        "-g",
        "-h",
        "diff --git my file.swift my file.swift",
        "--- my file.swift\t",
        "+++ my file.swift\t",
        "@@ -7 +7 @@",
        "-old",
        "+new",
        "\\ No newline at end of file"
    ].joined(separator: "\n")

    let expected: [String: [ClosedRange<Int>]] = [
        "A.swift": [3...6, 20...20],
        "B.swift": [],
        "New.swift": [1...3],
        "my file.swift": [7...7]
    ]
    let got = parseChangedLines(sample)
    var problems: [String] = []
    for key in Set(expected.keys).union(got.keys).sorted() where expected[key] != got[key] {
        problems.append("PARSEUR DIFF  \(key) : attendu \(String(describing: expected[key])), obtenu \(String(describing: got[key]))")
    }
    return (expected.count, problems)
}

/// Contrôles embarqués du moteur : ce que « // expect: » ne peut pas exprimer.
func selfTestEngine(rules: [Rule], precise: Bool) -> (checked: Int, problems: [String]) {
    var checked = 0
    var problems: [String] = []
    func check(_ ok: Bool, _ label: String) {
        checked += 1
        if !ok { problems.append("MOTEUR  \(label)") }
    }
    func analyse(text: String, relativePath: String, literalUnwrapCalls: Set<String> = []) -> [Finding] {
        return scan(text: text, relativePath: relativePath, rules: rules, literalUnwrapCalls: literalUnwrapCalls, precise: precise).findings
    }

    let script = analyse(text: "#!/usr/bin/env swift\nlet a = b!", relativePath: "K.swift")
    check(script.map { $0.line } == [2], "lexer : shebang ignoré")

    let graded = scoreReport(answers: "D1\tA.swift\t10\tdefaut\thaut\tx\nD2\tA.swift\t40\tdefaut\thaut\ty\nL1\tB.swift\t5\tleurre\t-\tz",
                             report: "- Sources/A.swift:12 — trouvé\n- A.swift:40 RÉFUTÉ\nB.swift:5\nC.swift:1")
    check(graded?.found.count == 1 && graded?.missed.count == 1 && graded?.decoysCited.count == 1 && graded?.other == 1, "note du banc")

    // Carte sémantique : états, pistes et lignes refusées.
    func semantic(_ rows: String) -> (state: String, text: String) {
        return semanticReport(parseSemanticMap(rows))
    }
    let gap = semantic("Livre\tPrêt\tessentiel\tprésent\t\nPrêt\tAmi\tessentiel\tabsent\tdit\nLivre\tPub\tnon\tprésent\t")
    check(gap.state == "NON ATTEINT" && gap.text.contains("MANQUE ESSENTIEL   Prêt — Ami (dit)") && gap.text.contains("EN TROP            Livre — Pub")
          && gap.text.contains("PISTE              Livre — Ami, par Prêt") && gap.text.contains("présentes : 1/2"), "carte : manque, surplus, piste")
    let limits = semantic("A\tB\tutile\tprésent\t\nA\tRéseau\tnon\tabsent\t\nB\tRéseau\tnon\tabsent\t\nC\tRéseau\tnon\tabsent\t\nA\tC\t?\tabsent\t").text
    check(!limits.contains("ISOLÉ              Réseau") && limits.contains("ISOLÉ              C") && limits.contains("écarté en entier : Réseau")
          && limits.contains("3 relations à décider"), "carte : une limite voulue est une seule décision")
    let oneNo = semantic("Livre\tPrêt\tessentiel\tprésent\t\nPrêt\tAmi\tessentiel\tprésent\t\nLivre\tAmi\tutile\tprésent\t\nLivre\tPub\tnon\tabsent\t").text
    check(!oneNo.contains("écarté en entier") && oneNo.contains("6 relations à décider") && oneNo.contains("2 encore indécise(s)"), "carte : un seul « non » n'écarte pas un concept entier")
    let hub = semantic(["A", "B", "C", "D", "E"].map { "Hub\t\($0)\tutile\tprésent\t" }.joined(separator: "\n")).text
    check(hub.components(separatedBy: "PISTE ").count == 11 && !hub.contains("voir la carte"), "pistes : toutes montrées, sans quota")
    let uneven = semantic("A\tB\tessentiel\tprésent\t\nB\tC\tutile\tprésent/présent\t\nA\t!Z\t?\tabsent\t").text
    check(uneven.contains("LECTURES INÉGALES : 2 relation(s)"), "lectures : nombre inégal signalé")
    let halfRead = semantic("A\tB\tessentiel\tprésent/présent\t\t\nA\tC\tessentiel\tprésent\t\t\nA\t!Z\t?\tabsent\t\t")
    check(halfRead.state == "NON MESURÉ" && halfRead.text.contains("A — C (lectures : présent/?)") && halfRead.text.contains("pas vraiment éprouvés"), "lectures : une lecture manquante n'est pas un accord")
    let old = semantic("A\tB\tessentiel\tabsent\timportance supposée : je prête\nA\tC\t?\tprésent\tmain.swift:12").text
    check(old.contains("À CONFIRMER        A — B") && !old.contains("MANQUE ESSENTIEL") && old.contains("JAMAIS DIT         A — C (main.swift:12)"), "carte de la 5.0 : source comprise")
    check(["L'ami\tB\tutile\tabsent\t\nL’ami\tC\tutile\tabsent\t", "Sous-titre\tB\tutile\tabsent\t\nSous titre\tC\tutile\tabsent\t"].allSatisfy { parseSemanticMap($0).error != nil }
          && parseSemanticMap("C++\tC\tutile\tabsent\t").error == nil, "carte : apostrophe et trait d'union")
    let half = semantic("A\tC\tessentiel\tprésent\t\t\nB\tC\tessentiel\tprésent\t\t\nA\tB\t?\tpartiel\t\tA copie B, z.swift:4").text
    check(!half.contains("PISTE") && half.contains("A — B (partiel) : A copie B"), "relation à demander : ce que fait le projet est montré")
    check(semantic("A\tB\tessentiel\tabsent\t\nC\tD\tessentiel\tabsent\t").text.contains("éloigné de l'idée : A, B, C, D"), "signature : égalités toutes nommées")
    check(semantic("A\tB\tessentiel?\tprésent\t\nA\tC\tutile\tabsent\t").state == "NON ATTEINT"
          && semantic("A\tB\tessentiel\tprésent\t\nA\tC\tessentiel?\tabsent\t").state == "NON MESURÉ", "importance supposée : ne cache aucun manque")
    check(semantic("A\tB\tessentiel\tabsent\t\nA\t!Z\t?\tprésent\t").state == "NON MESURÉ"
          && semantic("A\tB\tessentiel\tprésent\t\nA\t!Z\t?\t?/?\t").text.contains("pas vraiment éprouvés"), "concept piège : lecture trompée ou muette")
    check(parseSemanticMap("#tag\tRecherche\tessentiel\tabsent\t").error != nil && parseSemanticMap("# A\tB\tC").error == nil && parseSemanticMap("#titre").error == nil
          && parseSemanticMap("Étagère\tB\tutile\tabsent\t\nEtagère\tC\tutile\tabsent\t").error != nil, "carte : concept perdu ou dédoublé refusé")
    check(semantic("A\tB\tessentiel\tprésent\t").state == "À VALIDER PAR L'UTILISATEUR", "carte : jamais atteinte sans l'utilisateur")
    check(semantic("A\tB\t?\tprésent\t").state == "NON MESURÉ" && semantic("A\tB\tessentiel\t?\t").state == "NON MESURÉ", "carte : non mesurée")
    check(semantic("A\tB\tessentiel\tabsent\t\nA\tC\tessentiel\t?\t").state == "NON ATTEINT"
          && semantic("A\tB\tutile\tabsent\t\nA\tC\tutile\tabsent\t").state == "NON ATTEINT", "carte : un manque prouvé l'emporte sur une inconnue")
    // Une carte entièrement remplie doit rester parlante : pistes, relations jamais dites, sensibilité au projet.
    let full = "A\tB\tessentiel\tprésent\t\nB\tC\tessentiel\tprésent\t\nA\tC\t?\t"
    check(semantic(full + "absent\t").text.contains("PISTE              A — C, par B") && semantic(full + "absent\t").text.contains("À DEMANDER         A — C"), "carte pleine : piste et question")
    check(semantic(full + "présent\t").text.contains("JAMAIS DIT         A — C") && !semantic(full + "présent\t").text.contains("PISTE")
          && semantic(full + "présent\t").text != semantic(full + "absent\t").text, "carte pleine : ce que fait le projet se voit")
    let shape = { (pairs: String) -> String in semantic(pairs).text }
    check(shape("A\tB\tutile\tabsent\t\nA\tC\tutile\tabsent\t\nB\tC\tutile\tprésent\t\nB\tD\tutile\tprésent\t").contains("éloigné de l'idée : A"), "signature : concept isolé du projet désigné")
    let two = semantic("A\tB\tessentiel\tprésent/absent\t\nB\tC\tessentiel\tprésent/présent\t")
    check(two.state == "NON MESURÉ" && two.text.contains("désaccord sur 1 relation(s) sur 2") && two.text.contains("À VÉRIFIER         A — B"), "lectures : un désaccord ne compte jamais comme présent")
    check(semantic("A\tB\tessentiel\tprésent\t").text.contains("une seule") && !semantic("A\tB\tessentiel\tprésent\t").text.contains("désaccord"), "lectures : stabilité non mesurée, dit")
    let fooled = semantic("A\tB\tessentiel\tprésent\t\nA\t!Piège\t?\tpartiel\t"), wary = semantic("A\tB\tessentiel\tprésent\t\nA\t!Piège\t?\tabsent\t")
    check(fooled.state == "NON MESURÉ" && fooled.text.contains("LECTURE DOUTEUSE") && wary.state == "À VALIDER PAR L'UTILISATEUR" && wary.text.contains("2 concepts"), "concept piège : éprouve le lecteur, hors des comptes")
    check(semantic("A\tB\tessentiel?\tabsent\t").text.contains("À CONFIRMER        A — B (importance supposée : essentiel)"), "importance supposée : à confirmer")
    check(semantic("A\tB\tutile\tprésent\tA résume B\tA liste B, x.swift:3").text.contains("voulu    : A résume B\n      constaté : A liste B, x.swift:3"), "sens du lien : les deux phrases côte à côte")
    check(["A\tB\toui\tprésent\t", "A\tA\tutile\tprésent\t", "A\tB\tutile", "A\tB\tutile\tabsent\t\nB\tA\tnon\tabsent\t", "Prêt\tB\tutile\tabsent\t\nprêt\tC\tutile\tabsent\t",
           "A\tB\tutile\tprésent/oui\t", "A\tB\tnon?\tabsent\t"]
        .allSatisfy { parseSemanticMap($0).error != nil }, "carte : lignes invalides refusées")

    // Secrets : aucun extrait d'une ligne sensible ne doit contenir la valeur.
    let secretLine = "let apiKey = \"valeur_factice_1234\"; print(x!) // TODO retirer"
    let secretScan = analyse(text: secretLine, relativePath: "S.swift")
    check(secretScan.count >= 3 && !secretScan.contains { $0.excerpt.contains("valeur_factice") },
          "secret : masqué dans tous les constats de la ligne")

    // Processus : stderr séparé quand on lit une liste de fichiers.
    let split = runRaw("sh", ["-c", "echo avertissement >&2; printf A.swift"], cwd: nil, timeout: 10, mergeStderr: false)
    check(split.output == "A.swift" && split.errorOutput.contains("avertissement"), "processus : stderr hors de la sortie")

    // Diff d'un fichier CRLF : les deux blocs doivent être lus.
    let crlf = "+++ A.swift\n@@ -1 +1 @@\n-a\r\n+b\r\n@@ -5 +5 @@\n-c\r\n+d\r\n+++ B.swift\n@@ -2 +2 @@\n-e\r\n+f\r\n"
    check(parseChangedLines(crlf) == ["A.swift": [1...1, 5...5], "B.swift": [2...2]], "diff : fichiers CRLF")

    // Processus : le délai tient même si l'enfant ignore SIGTERM et laisse un petit-fils.
    let stubborn = runRaw("sh", ["-c", "trap '' TERM; sleep 20 & wait"], cwd: nil, timeout: 1)
    check(stubborn.timedOut && stubborn.duration < 8, "processus : délai respecté (durée \(stubborn.duration) s)")

    // Collecte : un dossier métier nommé « checkouts » doit être analysé.
    let tree = NSTemporaryDirectory() + "audit-helper-tree-" + UUID().uuidString
    defer { _ = try? FileManager.default.removeItem(atPath: tree) }
    _ = try? FileManager.default.createDirectory(atPath: tree + "/checkouts", withIntermediateDirectories: true)
    _ = try? "x".write(toFile: tree + "/checkouts/C.swift", atomically: true, encoding: .utf8)
    check(collectSwiftFiles(rootURL: URL(fileURLWithPath: tree), isDirectory: true).files.count == 1, "collecte : dossier « checkouts »")

    // Préfiltre : chaque entrée de ruleNeedles désigne une règle existante, et chaque règle l'a reçu en entier.
    let ruleIds = Set(rules.map { $0.id })
    let orphans = ruleNeedles.keys.filter { !ruleIds.contains($0) }.sorted()
    check(orphans.isEmpty, "préfiltre : règle(s) inconnue(s) dans ruleNeedles : \(orphans.joined(separator: ", "))")
    let unfiltered = rules.filter { ruleNeedles[$0.id] != nil && $0.needles.count != ruleNeedles[$0.id]?.count }.map { $0.id }
    check(unfiltered.isEmpty, "préfiltre : aiguilles non transmises : \(unfiltered.joined(separator: ", "))")

    // Clés git à neutraliser : chaque motif compile, la table donne la bonne valeur, et la détection les voit toutes.
    check(inertGitKeys.allSatisfy { (try? NSRegularExpression(pattern: $0.pattern)) != nil }, "git : motifs de la table inertGitKeys valides")
    let sampleKeys: [(String, String?)] = [
        ("gpg.program", "false"), ("gpg.ssh.program", "false"), ("core.sshcommand", "false"), ("credential.helper", ""),
        ("credential.https://x.y.helper", ""), ("merge.m.driver", "false"), ("diff.external", "true"), ("diff.d.textconv", "cat"),
        ("submodule.s.update", "none"), ("core.pager", "cat"), ("protocol.ext.allow", "never"), ("user.name", nil), ("core.bare", nil)
    ]
    let wrongKeys = sampleKeys.filter { inertValue(forKey: $0.0) != $0.1 }.map { $0.0 }
    check(wrongKeys.isEmpty, "git : valeur inerte erronée pour \(wrongKeys.joined(separator: ", "))")
    if let detect = try? NSRegularExpression(pattern: riskyKeyPattern) {
        let missed = sampleKeys.filter { $0.1 != nil && detect.firstMatch(in: $0.0, options: [], range: NSRange(location: 0, length: $0.0.utf16.count)) == nil }.map { $0.0 }
        check(missed.isEmpty, "git : clés non détectées par --git-state : \(missed.joined(separator: ", "))")
    }

    // « a!=b » n'est PAS une comparaison : le compilateur lit « a! = b » (« cannot assign through '!' »). Les fixtures le couvrent ;
    // ici, la vraie comparaison avec espaces ne doit rien signaler.
    check(analyse(text: "if a != b { }\nif a !== b { }", relativePath: "N.swift").filter { $0.rule == "force-unwrap" }.isEmpty,
          "force-unwrap : « a != b » et « a !== b » ne sont pas signalés")

    // Lecture : un tube nommé ne bloque pas, un fichier ordinaire est lu.
    let pipePath = tree + "/tube.swift"
    if mkfifo(pipePath, 0o600) == 0 {
        let started = Date()
        check(readRegularFile(pipePath) == nil && Date().timeIntervalSince(started) < 3, "lecture : un tube nommé est refusé sans attendre")
    }
    check(readRegularFile(tree + "/checkouts/C.swift") == "x", "lecture : un fichier ordinaire est lu")
    let fifoRoot = collectSwiftFiles(rootURL: URL(fileURLWithPath: pipePath), isDirectory: false)
    check(fifoRoot.files.isEmpty && fifoRoot.skipped.count == 1, "collecte : un fichier racine spécial est signalé, pas lu")

    // Processus : ps répond, et l'arbre des descendants se lit.
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["5"]
    if (try? child.run()) != nil {
        check(descendants(of: getpid()).contains(child.processIdentifier), "processus : descendants() retrouve un enfant")
        child.terminate()
        child.waitUntilExit()
    }

    // Bloc trop long : le saut est signalé au lieu d'être silencieux.
    var cut = false
    let longBody = ["func a() {"] + Array(repeating: "x", count: 400) + ["}"]
    check(blockRange(longBody, from: 0, firstLineText: longBody[0], openWithin: 0, tooLong: &cut) == nil && cut, "bloc de plus de 300 lignes : saut signalé")
    cut = false
    check(blockRange(["func a() {", "}"], from: 0, firstLineText: "func a() {", openWithin: 0, tooLong: &cut) != nil && !cut, "bloc court : pas de signalement")

    // Secret dans un argument de commande : jamais recopié dans le rapport.
    let masked = runCommand("echo", ["password = \"FICTIF-argument\""], cwd: nil, timeout: 5)
    check(!masked.command.contains("FICTIF"), "commande : un secret en argument est masqué")

    // Configuration : liste blanche de force-unwrap, vérifiée sur les arguments.
    let unwraps = [
        "let a = URL(string: \"https://exemple.fr\")!",
        "let b = URL.init(string: \"https://é€.fr\")! /* c */",
        "let c = URL(string: host)!",
        "let d = URL(string: \"https://\\(host)\")!",
        "let e = other.URL(string: \"x\")!",
        "let f = NSRegularExpression(pattern: #\"\\d+\"#)!",
        "/* é */ let g = URL(string: \"x\")!"
    ].joined(separator: "\n")
    let listed = analyse(text: unwraps, relativePath: "U.swift", literalUnwrapCalls: ["URL", "NSRegularExpression"])
    check(listed.map { $0.line }.sorted() == [3, 4, 5], "config : liste blanche (lignes signalées \(listed.map { $0.line }))")
    let aligned = sanitize(unwraps)
    check(zip(aligned.code, aligned.bare).allSatisfy { $0.utf16.count == $1.utf16.count }, "lexer : colonnes de code et bare alignées")

    // Configuration : fautes refusées, motifs d'exclusion, désactivation et sévérité.
    let known: Set<String> = ["force-try", "debug-output"]
    let bad = ["[]", "{\"min_severty\": \"low\"}", "{\"rules\": {\"force-tri\": {}}}", "{\"min_severity\": \"haut\"}"]
    check(bad.allSatisfy { parseConfig(Data($0.utf8), knownRules: known).error != nil }, "config : erreurs détectées")
    let json = "{\"min_severity\": \"low\", \"exclude\": [\"Generated/\", \"*.pb.swift\", \"A/**/B.swift\"], \"rules\": {\"debug-output\": {\"severity\": \"high\"}}}"
    let parsed = parseConfig(Data(json.utf8), knownRules: known)
    check(parsed.error == nil && parsed.config.excludes("x/Generated/y/Z.swift") && parsed.config.excludes("m/a.pb.swift")
          && parsed.config.excludes("A/B.swift") && parsed.config.excludes("A/c/d/B.swift")
          && !parsed.config.excludes("Generator/Z.swift") && !parsed.config.excludes("x/A/B.swift"), "config : motifs d'exclusion")
    let sample = analyse(text: "print(1)\nlet a = try? f()", relativePath: "C.swift")
    let applied = parsed.config.apply(to: sample)
    check(applied.kept.map { $0.severity } == [.high] && applied.dropped == 1, "config : sévérité imposée puis seuil")

    // Référence : robuste au décalage de lignes, comptée, et un high n'est jamais masqué.
    let before = analyse(text: "print(1)\nprint(1)\nlet a = try! f()", relativePath: "B.swift")
    let after = analyse(text: "// ajout\n\n    print(1)\nprint(1)\nprint(1)\nlet a = try! f()", relativePath: "B.swift")
    let compared = applyBaseline(makeBaseline(before), to: after)
    check(compared.suppressed == 2 && compared.stale == 0 && compared.kept.count == 2, "référence : décalage et comptage")
    check(compared.kept.contains { $0.rule == "force-try" && $0.baselineState == "unchanged" }
          && compared.kept.contains { $0.rule == "debug-output" && $0.baselineState == "new" }, "référence : high conservé, nouveau signalé")
    let hidden = analyse(text: "let token = \"valeur_factice_AAAA\"", relativePath: "H.swift")
    let other = analyse(text: "let token = \"valeur_factice_BBBB\"", relativePath: "H.swift")
    check(hidden.first?.contentHash == other.first?.contentHash, "référence : l'empreinte ne dépend pas de la valeur secrète")
    let longer = analyse(text: "let token = \"valeur_factice_plus_longue\"", relativePath: "H.swift")
    check(hidden.first?.contentHash != longer.first?.contentHash, "référence : un secret de longueur différente est nouveau")

    // SARIF : empreintes stables au décalage, uniques entre doublons, URI encodée.
    func prints(_ source: String) -> (ids: [String], uris: [String]) {
        let found = analyse(text: source, relativePath: "Dos sier/é.swift")
        let document = sarifDocument(findings: found, rules: rules, uriPrefix: "app/", notes: [], successful: true)
        let results = ((document["runs"] as? [[String: Any]])?.first?["results"] as? [[String: Any]]) ?? []
        let ids = results.compactMap { ($0["partialFingerprints"] as? [String: String])?["primaryLocationLineHash"] }
        let uris = results.compactMap { result -> String? in
            let location = (result["locations"] as? [[String: Any]])?.first?["physicalLocation"] as? [String: Any]
            return (location?["artifactLocation"] as? [String: String])?["uri"]
        }
        return (ids, uris)
    }
    let first = prints("print(1)\nprint(1)")
    let shifted = prints("\n\n  print(1)\nprint(1)")
    check(first.ids.count == 2 && Set(first.ids).count == 2 && first.ids == shifted.ids, "SARIF : empreintes")
    check(first.uris.first == "app/Dos%20sier/%C3%A9.swift", "SARIF : URI (\(first.uris.first ?? "?"))")

    return (checked, problems)
}

/// Auto-test : chaque ligne annotée « // expect: id » (ou « id:sévérité ») doit produire exactement ces règles ;
/// toute ligne sans annotation ne doit produire aucun constat. Le parseur de diff est contrôlé en plus.
func runSelfTest(path: String, rules: [Rule], precise: Bool) -> Int32 {
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
        fail("Chemin introuvable : \(path)")
    }
    let rootURL = URL(fileURLWithPath: path).standardizedFileURL
    let files = collectSwiftFiles(rootURL: rootURL, isDirectory: isDirectory.boolValue).files

    var truePositives = 0
    var missed = 0
    var spurious = 0
    var problems: [String] = []

    for url in files {
        let name = url.lastPathComponent
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            problems.append("ILLISIBLE \(name)")
            missed += 1
            continue
        }
        let raw = splitLines(text)
        let result = scan(text: text, relativePath: name, rules: rules, precise: precise)
        var actualRules: [Int: Set<String>] = [:]
        var actualWithSeverity: [Int: Set<String>] = [:]
        for finding in result.findings {
            actualRules[finding.line, default: []].insert(finding.rule)
            actualWithSeverity[finding.line, default: []].insert("\(finding.rule):\(finding.severity.rawValue)")
        }

        for (index, line) in raw.enumerated() {
            let expected = parseExpectations(line)
            let gotRules = actualRules[index + 1] ?? []
            let gotFull = actualWithSeverity[index + 1] ?? []
            for item in expected {
                if !gotRules.contains(item.rule) {
                    missed += 1
                    problems.append("MANQUÉ   \(name):\(index + 1)  attendu « \(item.rule) »")
                } else if let severity = item.severity, !gotFull.contains("\(item.rule):\(severity)") {
                    missed += 1
                    problems.append("SÉVÉRITÉ \(name):\(index + 1)  « \(item.rule) » attendu en « \(severity) »")
                } else {
                    truePositives += 1
                }
            }
            let expectedRules = Set(expected.map { $0.rule })
            for id in gotRules.subtracting(expectedRules).sorted() {
                spurious += 1
                problems.append("EN TROP  \(name):\(index + 1)  « \(id) » non attendu")
            }
        }
    }

    let diffCheck = selfTestChangedLines()
    let filterCheck = selfTestLineFilter()
    let pathCheck = selfTestPaths()
    let engineCheck = selfTestEngine(rules: rules, precise: precise)
    let embeddedProblems = diffCheck.problems + filterCheck.problems + pathCheck.problems + engineCheck.problems
    missed += embeddedProblems.count
    problems.append(contentsOf: embeddedProblems)

    if truePositives + missed == 0 {
        problems.append("Aucune annotation « // expect: » trouvée : auto-test vide, donc sans valeur.")
        missed += 1
    }

    print("analyse : \(precise ? "arbre syntaxique" : "expressions régulières")")
    print("auto-test des règles : \(files.count) fichier(s), attendus=\(truePositives + missed - embeddedProblems.count), trouvés=\(truePositives), manqués=\(missed), en trop=\(spurious)")
    print("contrôles embarqués (parseur de diff, filtre par ligne, chemins, moteur) : \(diffCheck.checked + filterCheck.checked + pathCheck.checked + engineCheck.checked), échecs : \(embeddedProblems.count)")
    for problem in problems { print("  " + problem) }
    print(missed + spurious == 0 ? "RÉSULTAT : OK" : "RÉSULTAT : ÉCHEC")
    return missed + spurious == 0 ? 0 : 1
}

// MARK: - Programme principal

func runAudit(_ argv: [String]) -> Int32 {
    let options = parseOptions(argv)
    let precise = syntaxAvailable && !options.noSyntax
    if let fixtures = options.selftest {
        return runSelfTest(path: fixtures, rules: makeRules(), precise: precise)
    }
    if let score = options.score {
        return runScore(answers: score.answers, report: score.report)
    }
    if let map = options.semanticMap { return runSemanticMap(map) }
    if options.gitState {
        return printGitState(root: canonicalPath(options.root), timeout: options.timeout)
    }
    let fm = FileManager.default

    var isDirectory: ObjCBool = false
    guard fm.fileExists(atPath: options.root, isDirectory: &isDirectory) else {
        fail("Chemin introuvable : \(options.root)")
    }
    let isDir = isDirectory.boolValue
    let rootPath = canonicalPath(options.root)
    let rootURL = URL(fileURLWithPath: rootPath)

    // D'abord : ne rien écraser par erreur, avant tout travail.
    if let path = options.manifest { requireOwnFile(path, as: Manifest.self, flag: "--manifest") }
    if let path = options.baselineWrite { requireOwnFile(path, as: Baseline.self, flag: "--baseline-write") }

    // 1. Collecte des fichiers .swift
    let collected = collectSwiftFiles(rootURL: rootURL, isDirectory: isDir)
    let files = collected.files
    let testContext = projectContext(of: isDir ? rootPath : rootURL.deletingLastPathComponent().path)

    // 2. Analyse statique heuristique
    let rules = makeRules()
    var config = Config()
    if let configPath = options.config {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: configPath)) else {
            fail("Configuration illisible : \(configPath)")
        }
        let known = Set(rules.map { $0.id } + multiLineRules.map { $0.id })
        let parsed = parseConfig(data, knownRules: known)
        if let error = parsed.error { fail("Configuration \(configPath) : \(error)") }
        config = parsed.config
    }
    var knownFindings: Baseline? = nil
    if let baselinePath = options.baseline {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: baselinePath)),
              let decoded = try? JSONDecoder().decode(Baseline.self, from: data), decoded.version == 1 else {
            fail("Référence illisible ou de version inconnue : \(baselinePath)")
        }
        knownFindings = decoded
    }
    var excluded = 0
    var filteredByConfig = 0
    var allowedByConfig = 0
    var skippedBlocks = 0
    var findings: [Finding] = []
    var unreadable: [String] = []
    var suppressed = 0
    var muted: [Finding] = []
    var scannedLines = 0

    // Modes incrémentaux (facultatifs)
    var incrementalNote: String? = nil
    var changedSet: Set<String>? = nil
    var oldManifest: Manifest? = nil
    let mode = toolVersion + (precise ? "+syntaxe" : "")
    let engine = config.fingerprint.isEmpty ? mode : mode + "|" + config.fingerprint
    var newManifest = Manifest(version: 1, files: [:], engine: engine)
    var skippedUnchanged = 0
    var changedLineMap: [String: [ClosedRange<Int>]]? = nil
    var droppedFindings: [Finding] = []
    var keptHighOutside = 0
    let lineFilterExempt: Set<String> = ["pipe-wait-order", "test-without-assertion", "racy-shared-mutation", "long-file", "empty-catch"]
    var scannedFiles = 0

    if let ref = options.changedSince {
        guard isDir else { fail("--changed-since exige un dossier.") }
        let changed = gitChangedFiles(root: rootPath, ref: ref, timeout: options.timeout)
        if let error = changed.error { fail(error) }
        changedSet = changed.files
        if options.changedLines {
            let lines = gitChangedLineRanges(root: rootPath, ref: ref, timeout: options.timeout)
            if let error = lines.error { fail(error) }
            changedLineMap = lines.ranges
        }
        incrementalNote = "Incrémental : seuls les fichiers modifiés depuis \(ref) (et les fichiers non suivis) sont analysés."
    }
    if let manifestPath = options.manifest {
        guard isDir else { fail("--manifest exige un dossier.") }
        if let data = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)),
           let decoded = try? JSONDecoder().decode(Manifest.self, from: data), decoded.engine == engine {
            oldManifest = decoded
            incrementalNote = "Incrémental par empreintes : les fichiers inchangés depuis le dernier passage ne sont pas ré-analysés."
        } else {
            incrementalNote = "Manifeste absent, illisible ou produit par un autre moteur : passe complète, manifeste réécrit."
        }
    }

    for url in files {
        let relative = relativePath(of: url, root: rootPath)
        if config.excludes(relative) {
            excluded += 1
            continue
        }
        if let changed = changedSet, !changed.contains(relative) {
            skippedUnchanged += 1
            continue
        }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
            unreadable.append(relative)
            continue
        }
        let hash = fnv1a64(data)
        if let previous = oldManifest, previous.files[relative] == hash {
            newManifest.files[relative] = hash
            skippedUnchanged += 1
            continue
        }
        var result = scan(text: text, relativePath: relative, rules: rules, literalUnwrapCalls: config.literalUnwrapCalls,
                          testContext: testContext, precise: precise)
        muted.append(contentsOf: result.muted.filter { !config.disabledRules.contains($0.rule) })
        let configured = config.apply(to: result.findings)
        result.findings = configured.kept
        filteredByConfig += configured.dropped
        allowedByConfig += result.allowed
        skippedBlocks += result.skippedBlocks
        // Un fichier avec un constat high n'est pas mémorisé : il sera ré-analysé tant que le défaut existe.
        if !result.findings.contains(where: { $0.severity == .high }) { newManifest.files[relative] = hash }
        var kept: [Finding] = []
        if let lineMap = changedLineMap, let fileRanges = lineMap[relative] {
            for finding in result.findings {
                switch lineFilterVerdict(rule: finding.rule, severity: finding.severity, line: finding.line,
                                         ranges: fileRanges, exempt: lineFilterExempt) {
                case .keep:
                    kept.append(finding)
                case .keepOutside:
                    var marked = finding
                    marked.outsideChangedLines = true
                    kept.append(marked)
                    keptHighOutside += 1
                case .drop:
                    droppedFindings.append(finding)
                }
            }
        } else {
            kept = result.findings
        }
        findings.append(contentsOf: kept)
        suppressed += result.suppressed
        scannedLines += result.lines
        scannedFiles += 1
    }

    var incrementalWarning: String? = nil
    var incrementalSuspect = false
    if let changed = changedSet, scannedFiles == 0 {
        let changedSwift = changed.filter { $0.hasSuffix(".swift") && !config.excludes($0) }
        if changedSwift.isEmpty {
            incrementalWarning = "Aucun fichier .swift modifié depuis \(options.changedSince ?? "la référence") selon git : rien n'a été analysé."
        } else {
            incrementalSuspect = true
            incrementalWarning = "ATTENTION : git signale \(changedSwift.count) fichier(s) .swift modifié(s) mais aucun n'a été retrouvé dans le périmètre analysé (dossier différent de la racine git, lien symbolique ?) : analyse incrémentale NON FIABLE, relancer sans --changed-since."
        }
    }

    findings.sort {
        if $0.severity.rank != $1.severity.rank { return $0.severity.rank < $1.severity.rank }
        if $0.file != $1.file { return $0.file < $1.file }
        if $0.line != $1.line { return $0.line < $1.line }
        if $0.column != $1.column { return $0.column < $1.column }
        return $0.rule < $1.rule
    }

    // La référence s'écrit à partir de TOUS les constats, avant masquage et avant troncature.
    var baselineNotes: [String] = []
    if let writePath = options.baselineWrite {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            try encoder.encode(makeBaseline(findings)).write(to: URL(fileURLWithPath: writePath), options: .atomic)
        } catch {
            fail("Référence non écrite : \(error)")
        }
        baselineNotes.append("Référence écrite : \(findings.count) constat(s) dans \(writePath).")
        if !unreadable.isEmpty { baselineNotes.append("ATTENTION : référence partielle, \(unreadable.count) fichier(s) illisible(s).") }
    }
    var baselineSuppressed: Int? = nil
    var baselineStale: Int? = nil
    if let known = knownFindings {
        let result = applyBaseline(known, to: findings)
        findings = result.kept
        baselineSuppressed = result.suppressed
        // « Obsolète » n'a de sens que sur une analyse complète.
        if changedSet == nil && oldManifest == nil { baselineStale = result.stale }
        let keptHigh = findings.filter { $0.baselineState == "unchanged" }.count
        baselineNotes.append("Référence : \(result.suppressed) constat(s) connu(s) masqué(s), \(keptHigh) constat(s) high connu(s) conservé(s)\(baselineStale.map { ", \($0) entrée(s) obsolète(s)" } ?? "").")
    }

    var bySeverity: [String: Int] = ["high": 0, "medium": 0, "low": 0, "info": 0]
    var byRule: [String: Int] = [:]
    for f in findings {
        bySeverity[f.severity.rawValue, default: 0] += 1
        byRule[f.rule, default: 0] += 1
    }

    // 3. Build / tests / lint (facultatifs)
    var commands: [CommandResult] = []
    var notes: [String] = []
    var testsRan = false
    var lintRan = false
    if let note = incrementalNote { notes.append(note) }
    notes.append(contentsOf: baselineNotes)
    if options.config != nil {
        notes.append("Configuration : \(excluded) fichier(s) exclu(s), \(filteredByConfig) constat(s) désactivé(s) ou sous le seuil, \(allowedByConfig) force unwrap autorisé(s) (arguments littéraux).")
    }
    if skippedBlocks > 0 {
        notes.append("\(skippedBlocks) bloc(s) de plus de 300 lignes n'ont pas été contrôlés (test-without-assertion, racy-shared-mutation) : à relire à la main.")
    }
    if let warning = incrementalWarning {
        notes.append(warning)
        FileHandle.standardError.write(Data((warning + "\n").utf8))
    }
    if changedLineMap != nil {
        notes.append("Filtre par ligne : \(droppedFindings.count) constat(s) non critiques sur des lignes inchangées écarté(s) (résumé et liste plafonnée dans filteredBySeverity / filteredFindings) ; \(keptHighOutside) constat(s) high sur des lignes inchangées conservé(s) et marqués outsideChangedLines. Un défaut non critique déjà présent dans un fichier modifié peut donc ne pas apparaître. Ne sont pas filtrés : les contrôles multi-lignes (pipe-wait-order, test-without-assertion, racy-shared-mutation, empty-catch), long-file et les fichiers non suivis. git diff REF compare le répertoire de travail et l'index à REF : les modifications non commitées comptent.")
    }
    if let manifestPath = options.manifest {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(newManifest).write(to: URL(fileURLWithPath: manifestPath), options: .atomic)
        } catch {
            notes.append("Manifeste non écrit : \(error)")
        }
    }

    if options.tests {
        if !isDir {
            notes.append("--tests ignoré : le chemin n'est pas un dossier.")
        } else {
            let top = (try? fm.contentsOfDirectory(atPath: rootPath)) ?? []
            let hasPackage = top.contains("Package.swift")
            let xcodeItems = top.filter { $0.hasSuffix(".xcworkspace") || $0.hasSuffix(".xcodeproj") }.sorted()

            // Le faux « git » vit dans son propre dossier, jamais dans celui que le profil laisse inscriptible.
            let guardFolder = canonicalPath(NSTemporaryDirectory()) + "/audit-helper-git-" + UUID().uuidString
            _ = try? fm.createDirectory(atPath: guardFolder, withIntermediateDirectories: true)
            defer { _ = try? fm.removeItem(atPath: guardFolder) }
            let sandbox = options.sandbox && hasPackage ? makeSandbox(root: rootPath, guardFolder: guardFolder) : nil
            defer { if let temporary = sandbox?.temporary { _ = try? fm.removeItem(atPath: temporary) } }
            let risky = riskyRepositories(root: rootPath, timeout: options.timeout)
            let environment = buildEnvironment(base: sandbox?.environment, folder: guardFolder, risky: risky)
            if !risky.isEmpty {
                let list = risky.map { "\($0.folder) (\($0.settings.joined(separator: ", ")))" }.joined(separator: " ; ")
                notes.append("ATTENTION : configuration git capable d'exécuter du code, neutralisée pendant les tests : \(list)")
            }
            func swift(_ arguments: [String]) -> CommandResult {
                let command = (sandbox?.prefix ?? []) + ["swift"] + arguments + (sandbox?.swiftArguments ?? [])
                var result = runCommand(command[0], Array(command.dropFirst()), cwd: rootPath, timeout: options.timeout,
                                        environment: environment)
                if sandbox != nil { result.command = "[bac à sable] swift " + arguments.joined(separator: " ") }
                return result
            }

            /// Lance les tests --repeat fois, et s'arrête au premier échec.
            func repeatTests(_ run: () -> CommandResult) {
                for pass in 1...options.repeatCount {
                    let result = run()
                    commands.append(result)
                    testsRan = true
                    if result.exitCode != 0 || result.timedOut {
                        if pass < options.repeatCount { notes.append("Répétition arrêtée au premier échec (passage \(pass)/\(options.repeatCount)).") }
                        break
                    }
                }
            }

            if environment == nil {
                notes.append("Protection git impossible à mettre en place (temporaire non inscriptible) : build et tests NON lancés.")
            } else if options.sandbox && sandbox == nil {
                notes.append("Bac à sable indisponible (paquets SwiftPM seulement ; chemin sans guillemet ni barre oblique inverse) : build et tests NON lancés.")
            } else if hasPackage {
                if let active = sandbox { notes.append(active.note) }
                let build = swift(["build"])
                commands.append(build)
                let scanned = keychainUsers(root: rootPath, timeout: options.timeout)
                let keychain = scanned.users
                if !scanned.unread.isEmpty {
                    let names = scanned.unread.prefix(5).joined(separator: ", ") + (scanned.unread.count > 5 ? "…" : "")
                    notes.append("ATTENTION : \(scanned.unread.count) fichier(s) source(s) non lus par la détection du trousseau (illisibles, spéciaux ou de plus de 8 Mo : \(names)) : un appel au trousseau pourrait y échapper.")
                }
                let shown = keychain.prefix(5).joined(separator: ", ") + (keychain.count > 5 ? "…" : "")
                if sandbox != nil && !keychain.isEmpty {
                    notes.append("ATTENTION : ce code appelle le trousseau (\(shown)). Sous bac à sable, macOS proposerait de le réinitialiser : tests NON lancés. Sans --sandbox ils agiraient sur le vrai trousseau : accord explicite de l'utilisateur nécessaire.")
                } else if build.exitCode == 0 {
                    if !keychain.isEmpty {
                        notes.append("ATTENTION : ce code appelle le trousseau (\(shown)) : ces tests ont agi avec le vrai trousseau.")
                    }
                    var args = ["test"]
                    if let kind = options.sanitize { args.append("--sanitize=\(kind)") }
                    if options.coverage { args.append("--enable-code-coverage") }
                    repeatTests { swift(args) }
                } else {
                    notes.append("swift build a échoué : swift test n'a pas été lancé.")
                }
            } else if !xcodeItems.isEmpty {
                if let scheme = options.scheme {
                    let container = xcodeItems.first(where: { $0.hasSuffix(".xcworkspace") }) ?? xcodeItems[0]
                    let flag = container.hasSuffix(".xcworkspace") ? "-workspace" : "-project"
                    var args = [flag, container, "-scheme", scheme, "-destination", "platform=macOS"]
                    switch options.sanitize {
                    case "thread": args += ["-enableThreadSanitizer", "YES"]
                    case "address": args += ["-enableAddressSanitizer", "YES"]
                    case "undefined": args += ["-enableUndefinedBehaviorSanitizer", "YES"]
                    default: break
                    }
                    if options.coverage { args += ["-enableCodeCoverage", "YES"] }
                    args.append("test")
                    repeatTests { runCommand("xcodebuild", args, cwd: rootPath, timeout: options.timeout, environment: environment) }
                    notes.append("Destination supposée : macOS. Pour iOS, lancer xcodebuild manuellement avec la bonne destination.")
                } else {
                    notes.append("Projet Xcode détecté (\(xcodeItems.joined(separator: ", "))) sans Package.swift : relancer avec --scheme NOM (liste : xcodebuild -list).")
                }
            } else {
                notes.append("Ni Package.swift ni projet Xcode à la racine : tests non lancés.")
            }
        }
    }

    if options.lint {
        // /usr/bin/env renvoie 127 si l'outil manque.
        let probe = runCommand("swiftlint", ["version"], cwd: nil, timeout: 30)
        if probe.exitCode == 0 {
            // Fichier unique : le passer en argument, sinon swiftlint analyse tout le dossier courant.
            var args = ["lint", "--quiet"]
            if !isDir { args.append(rootPath) }
            let lintRoot = isDir ? rootPath : rootURL.deletingLastPathComponent().path
            commands.append(runCommand("swiftlint", args, cwd: lintRoot, timeout: options.timeout))
            lintRan = true
        } else {
            notes.append("swiftlint n'est pas installé : lint non exécuté.")
        }
    }

    // Ce qui rend « --strict » rouge : un contrôle demandé qui n'a pas eu lieu n'est pas un succès.
    var strictReasons: [String] = []
    if (bySeverity["high"] ?? 0) > 0 { strictReasons.append("constat high") }
    if commands.contains(where: { $0.exitCode != 0 || $0.timedOut }) { strictReasons.append("commande en échec") }
    if incrementalSuspect { strictReasons.append("analyse incrémentale non fiable") }
    if options.tests && !testsRan { strictReasons.append("tests demandés mais non exécutés") }
    if options.lint && !lintRan { strictReasons.append("lint demandé mais non exécuté") }
    if !unreadable.isEmpty { strictReasons.append("\(unreadable.count) fichier(s) illisible(s)") }
    let notAnalyzed = collected.skipped.filter { !config.excludes($0.path) && !config.excludes($0.path + "/") }
        .map { "\($0.path) — \($0.reason)" }.sorted()
    if !notAnalyzed.isEmpty {
        strictReasons.append("\(notAnalyzed.count) élément(s) non analysé(s)")
        notes.append("ATTENTION : \(notAnalyzed.count) élément(s) non analysé(s) (voir skippedPaths) ; les exclure avec --config si c'est voulu.")
    }
    if scannedFiles == 0 && changedSet == nil && oldManifest == nil {
        strictReasons.append("aucun fichier .swift analysé")
        notes.append("ATTENTION : aucun fichier .swift analysé.")
    }
    if !options.tests && (options.sanitize != nil || options.coverage || options.repeatCount > 1 || options.scheme != nil) {
        notes.append("--sanitize, --coverage, --repeat et --scheme sont sans effet sans --tests.")
    }
    if options.strict && !strictReasons.isEmpty {
        notes.append("--strict en échec : \(strictReasons.joined(separator: " ; ")).")
    }

    // 4. Rapport
    let shown = Array(findings.prefix(options.maxFindings))
    if shown.count < findings.count {
        notes.append("Liste tronquée à \(shown.count) constats sur \(findings.count) (voir --max-findings) ; les plus graves sont en tête.")
    }

    let limitations = [
        "Analyse heuristique : faux positifs et faux négatifs possibles.",
        precise ? "Arbre syntaxique pour force-unwrap, force-try, force-cast et empty-catch ; les autres règles sont des motifs."
            : "Sans arbre syntaxique : le découpage du code est fait maison, une tournure rare peut le tromper.",
        "Aucune analyse de types, de flux de données ni de concurrence : ce script ne remplace ni le compilateur, ni un linter, ni la revue humaine.",
        "Les contrôles sur plusieurs lignes (tests sans assertion, mutation concurrente) comptent les accolades du code nettoyé : ils ne voient ni l'isolation par acteur, ni les assertions cachées dans des helpers au nom inhabituel.",
        "Un rapport sans constat ne prouve pas l'absence de défaut."
    ]

    var report = Report(tool: "audit-helper " + toolVersion, root: rootPath, scannedFiles: scannedFiles,
                        scannedLines: scannedLines, unreadableFiles: unreadable, suppressed: suppressed,
                        incremental: incrementalNote, skippedUnchanged: skippedUnchanged,
                        totalFindings: findings.count, findingsShown: shown.count,
                        bySeverity: bySeverity, byRule: byRule, findings: shown,
                        commands: commands, notes: notes, limitations: limitations)
    if !notAnalyzed.isEmpty { report.skippedPaths = notAnalyzed }
    if !muted.isEmpty { report.suppressedHigh = muted.prefix(50).map { "\($0.file):\($0.line) \($0.rule)" } }
    report.baselineSuppressed = baselineSuppressed
    report.baselineStale = baselineStale
    if options.config != nil {
        report.excludedFiles = excluded
        report.filteredByConfig = filteredByConfig
        report.allowedByConfig = allowedByConfig
    }
    if changedLineMap != nil {
        var droppedBySeverity: [String: Int] = [:]
        for finding in droppedFindings { droppedBySeverity[finding.severity.rawValue, default: 0] += 1 }
        let ordered = droppedFindings.sorted {
            if $0.severity.rank != $1.severity.rank { return $0.severity.rank < $1.severity.rank }
            if $0.file != $1.file { return $0.file < $1.file }
            return $0.line < $1.line
        }
        report.filteredFindings = Array(ordered.prefix(50))
        report.filteredBySeverity = droppedBySeverity
        report.highOutsideChangedLines = keptHighOutside
    }

    if options.sarif {
        // GitHub attend des chemins relatifs à la racine du dépôt.
        let directory = isDir ? rootPath : rootURL.deletingLastPathComponent().path
        let prefix = runGit(["rev-parse", "--show-prefix"], root: directory, timeout: 30)
        let uriPrefix = prefix.exitCode == 0 ? prefix.output.trimmingCharacters(in: .newlines) : ""
        if changedSet != nil || oldManifest != nil || knownFindings != nil {
            let warning = "SARIF partiel (incrémental ou --baseline) : l'envoyer à GitHub marquerait les alertes absentes comme corrigées."
            notes.append(warning)
            FileHandle.standardError.write(Data(("ATTENTION : " + warning + "\n").utf8))
        }
        let document = sarifDocument(findings: findings, rules: rules, uriPrefix: uriPrefix, notes: notes,
                                     successful: strictReasons.allSatisfy { $0 == "constat high" })
        do {
            let data = try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            print(String(decoding: data, as: UTF8.self))
        } catch {
            fail("Encodage SARIF impossible : \(error)")
        }
    } else if options.text {
        print(renderText(report))
    } else {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(report)
            print(String(decoding: data, as: UTF8.self))
        } catch {
            fail("Échec de l'encodage JSON : \(error)")
        }
    }

    if options.strict && !strictReasons.isEmpty { return 2 }
    return 0
}

exit(runAudit(Array(CommandLine.arguments.dropFirst())))
