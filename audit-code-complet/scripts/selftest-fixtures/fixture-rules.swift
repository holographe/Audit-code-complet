// Fixtures de l'auto-test : ce fichier n'est PAS compilé, seulement analysé.
// Règle du jeu : une ligne annotée en fin de ligne par le marqueur « expect » suivi des identifiants doit produire exactement ces règles ; sans annotation, aucune.
let a1 = try! foo()                                    // expect: force-try
let a2 = x as! Foo                                     // expect: force-cast
let a3 = dict["k"]!                                    // expect: force-unwrap
let a4 = value!.count                                  // expect: force-unwrap
let a5 = alias! + 1                                    // expect: force-unwrap
let a6 = hasValue!                                     // expect: force-unwrap
let a7 = Int(values["port"]!)!                         // expect: int-conversion, force-unwrap
let n1 = a != b
let n2 = hasUpdates ? 1 : 2
let n3 = "ne jamais utiliser try! ici"
// try! dans un commentaire, as! aussi
fatalError("boom")                                     // expect: fatal-error
let p1 = UnsafeMutablePointer<Int>.allocate(capacity: 1)  // expect: unsafe-api
let args = ["/bin/sh", "-c", cmd]                      // expect: shell-exec
let t1 = Process()                                     // expect: process-launch
let t2 = popen(cmd, "r")                               // expect: process-launch
let t3 = filesystem(root)
let t4 = fs.system("x")
let k1 = NSAppleScript(source: s)                      // expect: dynamic-exec
let apiKey = "abcd1234efgh5678"                        // expect: secret-literal
let userName = "abcd1234efgh5678"
let password = "court"
let ghp = "ghp_abcdefghijklmnopqrstuvwxyz0123456789"   // expect: known-token
let u1 = "http://api.example.com/v1"                   // expect: insecure-http
let u2 = "http://localhost:8080"
let c1 = URLCredential(trust: trust)                   // expect: tls-bypass
let h1 = CC_MD5(ptr, len, out)                         // expect: weak-crypto
DispatchQueue.main.sync { work() }                     // expect: main-sync
final class Box: @unchecked Sendable {}                // expect: unchecked-concurrency
NotificationCenter.default.addObserver(self, selector: s, name: n, object: nil)  // expect: lifecycle-check
let f1 = FileHandle(forWritingAtPath: p)               // expect: resource-close
do { try f() } catch { }                               // expect: empty-catch
let v1 = try? f()                                      // expect: swallowed-error
print("debug")                                         // expect: debug-output
let m1 = obj.print("x")
// TODO: nettoyer                                      // expect: todo-marker
let q1 = total / count                                 // expect: division-check
let q2 = items.reduce(0, +) % size                     // expect: division-check
let q3 = total / 2
let r1 = Int(price * 100)                              // expect: int-conversion
let r2 = Int(exactly: price)
let w1 = baseDir + "/" + name                          // expect: path-concat
let d1 = "YYYY-MM-dd"                                  // expect: dateformat-week-year
let d2 = "yyyy-MM-dd"
Thread.sleep(forTimeInterval: 0.5)                     // expect: sleep-call
let z1 = value!   // audit:ignore force-unwrap
// audit:ignore force-unwrap
let z2 = value!
// audit:ignore autre-regle
let z3 = value!                                        // expect: force-unwrap
