# Checklist Swift (détaillée)

À utiliser pendant l'étape 3 du skill. Chaque point est une **question à vérifier**,
pas un défaut automatique.

## 1. Optionnels, erreurs, crashs
- `!`, `try!`, `as!`, `fatalError`, `preconditionFailure` : l'invariant est-il
  réellement garanti ? Sinon `guard let`, `do/catch`, `as?`.
- `try?` : la cause de l'échec est-elle perdue à tort ? `nil` est-il géré ?
- `catch { }` vide ou qui ne fait que `print` : l'erreur remonte-t-elle à l'appelant ?
- Accès aux collections : `array[i]`, `.first!`, `.removeFirst()` sur vide, `Range` inversé.
- Conversions numériques : `Int(double)` plante sur NaN/infini/hors plage →
  `Int(exactly:)`. Débordements : `+`, `*` plantent ; `&+` enveloppe silencieusement.
- Division par zéro et modulo par zéro (entiers).
- `String` : index par `Int` impossible ; `count` est O(n) ; comparaison Unicode
  (normalisation) ; `String(data:encoding:)` renvoie `nil` si encodage faux.
- Dates : `YYYY` (année de la semaine) au lieu de `yyyy` dans un `DateFormatter`/`dateFormat` donne
  une mauvaise année autour du 31 décembre (règle `dateformat-week-year`).
- `Codable` : décodage qui échoue sur un champ optionnel/absent ; stratégie de dates ;
  `try!` sur `JSONDecoder` ; clés qui changent entre versions.

## 2. Concurrence (Swift Concurrency, GCD, threads)
- État mutable partagé sans `actor`, verrou (`NSLock`, `OSAllocatedUnfairLock`) ou file série.
- `@unchecked Sendable`, `nonisolated(unsafe)` : la synchronisation est-elle réellement là ?
- `@MainActor` : toute mise à jour d'UI et d'état observé s'y fait-elle ?
- `DispatchQueue.main.sync` (interblocage), `semaphore.wait()` sur le fil principal,
  `Thread.sleep` ou boucle d'attente active dans du code `async`.
- `Task { }` non conservée ni annulée ; `Task.isCancelled` / `try Task.checkCancellation()`
  dans les boucles longues ; `Task.detached` perd l'isolation et la priorité.
- `withCheckedContinuation` : la continuation est reprise **exactement une fois**
  sur tous les chemins (y compris erreur et annulation).
- Réentrance des actors : un `await` au milieu d'une section critique invalide les invariants.
- Course « vérifier puis agir » (TOCTOU) sur fichiers ou état.
- Tests : exécuter plusieurs fois, avec `-sanitize=thread` (`swift test --sanitize=thread`).

## 3. Mémoire et durée de vie
- Cycles de rétention : fermeture qui capture `self` fortement et stockée par `self` ;
  `[weak self]` / `[unowned self]` (ce dernier plante si l'objet disparaît).
- Délégués déclarés `weak` ; observateurs `NotificationCenter` retirés ; `Timer`
  invalidé ; `AnyCancellable` conservé (sinon l'abonnement s'arrête aussitôt) ;
  KVO invalidé.
- Chargement complet en mémoire de gros fichiers (`Data(contentsOf:)`, `String(contentsOf:)`)
  → lecture en flux ; accumulation sans borne dans un tableau/dictionnaire/cache.

## 4. Fichiers et système
- Toutes les erreurs de `FileManager` traitées ; écriture atomique (`.atomic`) pour
  éviter les fichiers à moitié écrits ; permissions des fichiers créés.
- Chemins : jamais de concaténation de chaînes pour des chemins → `URL.appendingPathComponent` ;
  refuser `..` et liens symboliques sortant du dossier prévu (traversée de chemin) ;
  `standardizedFileURL` / `resolvingSymlinksInPath` avant comparaison.
- Fichiers temporaires : noms imprévisibles, dossier dédié, nettoyage.
- `FileHandle` fermé sur tous les chemins (`defer`) ; descripteurs non fuités.
- Encodage explicite à la lecture/écriture de texte.
- **Process** : pas de `/bin/sh -c` avec des données externes (utiliser l'exécutable +
  tableau d'arguments) ; lire le pipe **avant** `waitUntilExit()` (sinon blocage dès
  ~64 Ko) ; vérifier `terminationStatus` ; délai maximal et `terminate()` ; ne pas
  oublier `standardInput` ; environnement hérité.
- Sandbox/droits macOS : entitlements nécessaires et minimaux ; accès aux fichiers
  hors conteneur ; Hardened Runtime.

## 5. Réseau
- `URLSession` : délais d'attente, code HTTP vérifié (`HTTPURLResponse.statusCode`),
  taille de réponse bornée, redirections, annulation, nouvelle tentative avec arrêt.
- TLS : pas de contournement (`URLCredential(trust:)` sans évaluation réelle, ATS
  désactivé globalement) ; épinglage de certificat si justifié.
- URLs : `URL(string:)` renvoie `nil` → pas de `!` ; encodage des paramètres
  (`URLComponents`/`URLQueryItem`), jamais de concaténation.
- Aspiration/crawl de sites : respect de `robots.txt` si pertinent, limitation de
  débit, profondeur et taille maximales, détection de boucles d'URL, normalisation
  des URLs, protection contre le SSRF (adresses internes), nom de fichier local
  dérivé d'une URL assaini.

## 6. SwiftUI / AppKit / UIKit
- Propriété de l'état : `@State` (valeur locale), `@StateObject`/`@State` avec
  `@Observable` (possédé), `@ObservedObject`/`@Bindable` (reçu) ; un modèle recréé
  à chaque rafraîchissement perd son état.
- Aucun travail lourd ni effet de bord dans `body` ; `.task` plutôt que `onAppear { Task {} }`
  (annulation automatique) ; identifiants stables dans `ForEach` (pas `\.self` sur des
  valeurs non uniques, pas d'index mutable).
- Mises à jour de l'UI depuis un autre fil ; boucle de rafraîchissement
  (état modifié dans `body`).
- Accessibilité : étiquettes, taille de texte dynamique, contraste.

## 7. Sécurité
- Secrets dans le Trousseau (Keychain), pas dans le code, les plist ou les journaux ;
  pas de secret dans `UserDefaults`.
- `NSKeyedUnarchiver` : `requiresSecureCoding` ; pas de `unarchiveObject(with:)`.
- `NSAppleScript`, `dlopen`, `NSExpression(format:)` avec entrée non fiable.
- Cryptographie : CryptoKit, pas de MD5/SHA-1 pour la sécurité, pas d'IV fixe,
  nonces uniques, comparaison à temps constant, `SecRandomCopyBytes`/`SystemRandomNumberGenerator`
  pour l'aléatoire de sécurité.
- Schémas d'URL / liens universels : valider les paramètres reçus.
- Journaux (`Logger`, `print`) sans données personnelles ni secrets ; niveau `privacy`.

## 8. Performance
- Concaténation de chaînes en boucle ; `Array.contains` dans une boucle (O(n²)) →
  `Set` ; `sorted()` répétés ; regex recompilées à chaque appel.
- Travail synchrone sur le fil principal (I/O, décodage, réseau).
- Fuites lentes : caches sans éviction, images non redimensionnées.

## 9. Build et tests
- Version de Swift et mode de langage (`swiftLanguageModes`) ; avertissements traités ;
  `-warnings-as-errors` en intégration continue.
- XCTest ou Swift Testing : assertions réelles, `async` testé avec `await`
  (pas de `sleep`), tests indépendants de l'ordre, pas d'accès réseau réel,
  données temporaires nettoyées.
- Couverture des **cas d'échec** : fichier absent, réseau coupé, JSON invalide,
  entrée vide, annulation.
- Dépendances SwiftPM : versions épinglées (`Package.resolved` versionné), origine
  connue.
