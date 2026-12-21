import XCTest
@testable import Boutique

final class PanierTests: XCTestCase {
    func testTotal() {
        var panier = Panier()
        panier.lignes.append(Ligne(prix: 2, quantite: 3))
        _ = panier.total
    }

    func testPanierVide() {
        XCTAssertEqual(Panier().total, 0)
    }
}
