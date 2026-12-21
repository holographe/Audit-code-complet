// Contrôles du nettoyeur : chaînes brutes, interpolations, regex étendues, commentaires.
let raw1 = #"a "/*" b"#
let after1 = foo()!                       // expect: force-unwrap
let raw2 = #"C:\"#
let after2 = try! load()                  // expect: force-try
let s1 = "valeur=\(value!)"               // expect: force-unwrap
let s2 = "résultat \(try! compute())"     // expect: force-try
let s3 = "\(map["clé"]!)"                 // expect: force-unwrap
let s4 = "texte try! as! sans interpolation"
let s5 = #"brut \(pas!) interpolé"#
let s6 = #"brut \#(oui!) interpolé"#      // expect: force-unwrap
let rex = #/a\/*b/#
let after3 = bar as! Int                  // expect: force-cast
let multi = """
    try! /* ceci est du texte
    \(inside!) // expect: force-unwrap
    """
let after4 = /* commentaire /* imbriqué */ */ baz!   // expect: force-unwrap
// Regex nues /…/ : leur contenu ne doit ni ouvrir un commentaire ni une chaîne.
let bare1 = /\/*/
let after5 = try! load()                  // expect: force-try
let bare2 = text.firstMatch(of: /"[^"]*/)
let after6 = bar as! Int                  // expect: force-cast
return /a!b/
let after7 = foo()!                       // expect: force-unwrap
let notRegex1 = total / count             // expect: division-check
let notRegex2 = values.reduce(1, /) + last!   // expect: force-unwrap
let notRegex3 = a! / b! /* reste */       // expect: force-unwrap, division-check
let rex2 = #/ouverte sans fin
let after8 = try! load()                  // expect: force-try
// Déballages doubles et optionnel implicite d'un type générique.
let d1 = dict["k"]!!                      // expect: force-unwrap
var g1: Array<Int>!                       // expect: force-unwrap
let d2 = maybe?!.count                    // expect: force-unwrap
a!=b                                      // expect: force-unwrap
let e2 = c!==d                            // expect: force-unwrap
let n5 = a != b && c !== d
let n7 = !!flag
