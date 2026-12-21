# Checklist sécurité (tous langages)

Chaque point est une question à vérifier. Une piste n'est un défaut qu'une fois
confirmée (étape 4 du skill). Ne jamais recopier la valeur d'un secret trouvé.

## 1. Entrées et injections
- Toute donnée venant de l'extérieur (utilisateur, réseau, fichier, variable
  d'environnement, base, autre processus) est considérée non fiable.
- **Commande** : pas de `shell=True`, `sh -c`, `system()`, `exec` avec chaîne
  construite ; arguments passés en tableau ; liste blanche des commandes.
- **SQL** : requêtes paramétrées uniquement, jamais de concaténation.
- **Chemins** : normalisation, refus de `..` et des liens symboliques sortants,
  dossier racine imposé (traversée de chemin).
- **Modèles / HTML / JavaScript** : échappement selon le contexte (XSS) ;
  `eval`, `Function()`, `innerHTML`, `dangerouslySetInnerHTML` avec données externes.
- **Expressions régulières** : motifs imbriqués à backtracking catastrophique
  (ReDoS) sur entrée non bornée.
- **URLs côté serveur / aspirateurs** : SSRF (adresses internes, métadonnées cloud,
  `file://`), redirections, résolution DNS.
- **Désérialisation** : pas de `pickle`, `yaml.load`, `ObjectInputStream`,
  `NSKeyedUnarchiver` sans codage sécurisé sur des données non fiables.

## 2. Authentification, autorisation, sessions
- Contrôles d'accès faits **côté serveur** pour chaque ressource (pas seulement
  dans l'interface) ; identifiants d'objets non devinables ou vérifiés.
- Mots de passe : hachage lent salé (argon2, bcrypt, scrypt), jamais MD5/SHA-1 seul.
- Jetons : durée de vie, révocation, stockage sûr (Keychain, cookie `HttpOnly`/`Secure`).
- Comparaison de secrets à temps constant.
- Réinitialisation de mot de passe et authentification multi-facteur : pas de contournement.

## 3. Secrets et configuration
- Aucun secret dans le code, l'historique git, les fichiers de configuration versionnés,
  les journaux, les messages d'erreur, les rapports.
- Si un secret réel est trouvé : le révoquer et le régénérer ; nettoyer l'historique
  ne suffit pas.
- Valeurs de débogage désactivées en production ; messages d'erreur sans détails internes.

## 4. Cryptographie et transport
- HTTPS partout ; validation des certificats active ; pas de désactivation « temporaire ».
- Algorithmes modernes (AES-GCM, ChaCha20-Poly1305, SHA-256+, Ed25519) ; pas de
  chiffrement maison ; pas d'IV/nonce réutilisé ou fixe ; clés dérivées avec KDF.
- Aléatoire de sécurité : générateur cryptographique, pas `rand()` ni `Math.random()`.

## 5. Données et vie privée
- Collecte minimale ; chiffrement des données sensibles au repos si nécessaire.
- Journaux sans données personnelles ni secrets.
- Fichiers temporaires et sauvegardes avec permissions restreintes.

## 6. Ressources et déni de service
- Tailles bornées : corps de requête, fichiers, profondeur de récursion, nombre
  d'éléments, durée ; délais d'attente partout ; limitation de débit.
- Pas de boucle ou d'allocation dont la taille dépend d'une entrée non bornée.

## 7. Concurrence et fichiers
- Vérification puis usage (TOCTOU) sur fichiers/permissions ; création de fichiers
  avec `O_EXCL`/écriture atomique ; verrous cohérents.

## 8. Chaîne d'approvisionnement
- Dépendances : versions épinglées, fichier de verrouillage versionné, origine connue,
  absence d'alertes connues (`pip-audit`, `npm audit`, `cargo audit`, Dependabot, OSV).
- Scripts d'installation et plugins : sources vérifiées.
- Intégration continue : jetons à portée minimale, pas d'exécution de code de
  branches externes avec secrets.

## 9. Outils recommandés (si installés)
- Secrets : `gitleaks`, `trufflehog`.
- Analyse statique multilangage : `semgrep`.
- Python : `bandit`, `pip-audit` · JavaScript : `eslint-plugin-security`, `npm audit` ·
  Rust : `cargo audit`, `cargo clippy` · Go : `gosec`, `govulncheck` ·
  Swift : SwiftLint, compilateur en mode strict.
