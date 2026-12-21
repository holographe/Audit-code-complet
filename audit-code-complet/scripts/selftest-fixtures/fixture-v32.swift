// Défauts de règles corrigés en 3.2.0.
do { try f() } catch {                                   // expect: empty-catch
}
do { try f() } catch let error as MyError {}             // expect: empty-catch
do { try f() } catch {
    report(error)
}
let apiKey: String? = "valeur_factice_0001"              // expect: secret-literal
let headers = ["password": "valeur_factice_0002"]        // expect: secret-literal
let pair = (token: #"valeur_factice_0003"#, 0)           // expect: secret-literal
// ancienne clé retirée : AKIAIOSFODNN7EXAMPLE           // expect: known-token
formatter.dateFormat = "ddMMYYYY"                        // expect: dateformat-week-year
formatter.dateFormat = "YYYY-'W'ww"
let u = "http://localhost.pirate.example/x"              // expect: insecure-http
let v = "http://localhost:8080/x"
// Noms de secrets en français.
let cleApi = "valeur_factice_0004"                       // expect: secret-literal
let motDePasse = "valeur_factice_0005"                   // expect: secret-literal
let jeton = "valeur_factice_0006"                        // expect: secret-literal
let cle = "valeur_factice_0007"
