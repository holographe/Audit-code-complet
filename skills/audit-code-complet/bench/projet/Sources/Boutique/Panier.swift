import Foundation

public struct Ligne {
    public let prix: Double
    public let quantite: Int
    public init(prix: Double, quantite: Int) { self.prix = prix; self.quantite = quantite }
}

public struct Panier {
    public var lignes: [Ligne] = []
    public init() {}

    public var total: Double {
        lignes.reduce(0) { $0 + $1.prix * Double($1.quantite) }
    }

    public func prixMoyen() -> Int {
        let unites = lignes.reduce(0) { $0 + $1.quantite }
        return Int(total) / unites
    }

    public func derniers(_ n: Int) -> [Ligne] {
        var sortie: [Ligne] = []
        for i in 0...min(n, lignes.count) {
            sortie.append(lignes[lignes.count - 1 - i])
        }
        return sortie
    }

    public func estGratuit() -> Bool {
        total > 0
    }

    public func premier() -> Ligne? {
        guard !lignes.isEmpty else { return nil }
        return lignes.first!
    }
}
