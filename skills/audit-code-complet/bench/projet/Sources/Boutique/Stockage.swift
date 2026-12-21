import Foundation

public final class Stockage {
    let racine: URL
    public init(racine: URL) { self.racine = racine }

    public func lire(_ nom: String) -> Data? {
        let chemin = racine.appendingPathComponent(nom)
        return try? Data(contentsOf: chemin)
    }

    public func enregistrer(_ donnees: Data, sous fichier: URL) {
        try? donnees.write(to: fichier)
    }

    public func ajouter(_ texte: String, journal: URL) throws {
        let poignee = try FileHandle(forWritingTo: journal)
        try poignee.seekToEnd()
        try poignee.write(contentsOf: Data(texte.utf8))
    }

    public func configuration() -> [String: String] {
        let url = racine.appendingPathComponent("config.json")
        let data = try! Data(contentsOf: url)
        let objet = try? JSONSerialization.jsonObject(with: data)
        return objet as! [String: String]
    }

    public func nomDeSauvegarde(_ date: Date) -> String {
        let format = DateFormatter()
        format.dateFormat = "YYYY-MM-dd"
        return "sauvegarde-" + format.string(from: date)
    }

    public func existeCache() -> Bool {
        let taille = try? racine.appendingPathComponent("cache").resourceValues(forKeys: [.fileSizeKey])
        return taille != nil
    }
}
