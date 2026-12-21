import Foundation
import CommonCrypto

public enum Reseau {
    static let cleApi = "sk_live_FICTIF0123456789abcdef"
    static let accueil = URL(string: "https://exemple.invalid")!

    public static func requete(_ terme: String) -> URL? {
        URL(string: "http://api.exemple.invalid/recherche?q=" + terme)
    }

    public static func empreinte(_ motDePasse: String) -> [UInt8] {
        let data = Array(motDePasse.utf8)
        var sortie = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        _ = CC_MD5(data, CC_LONG(data.count), &sortie)
        return sortie
    }

    public static func journaliser(_ utilisateur: String, motDePasse: String) {
        print("connexion \(utilisateur) / \(motDePasse)")
    }
}

public final class Confiance: NSObject, URLSessionDelegate {
    public func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                           completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(.useCredential, challenge.protectionSpace.serverTrust.map { URLCredential(trust: $0) })
    }
}
