// Contrôle « test-without-assertion » : un test sans aucune assertion ne peut jamais échouer.
// Le nom de ce fichier se termine par Tests.swift : le script le traite comme un fichier de test.
import XCTest

final class FixtureTests: XCTestCase {
    func testVide() { }                                   // expect: test-without-assertion
    func testSansAssertion() {                            // expect: test-without-assertion:medium
        let value = compute()
        _ = value
    }
    func testSurvivesHostileInput() {                     // expect: test-without-assertion:low
        _ = compute()
    }
    func testNeverCrashesOrCorrupts() {                   // expect: test-without-assertion:medium
        _ = compute()
    }
    func testAvecAssertion() {
        XCTAssertEqual(compute(), 4)
    }
    func testAvecUnwrap() throws {
        let value = try XCTUnwrap(make())
        _ = value
    }
    func testNeLevePasDErreur() throws {
        _ = try Parser.parse("x")
    }
    func testAvecHelper() {
        assertValid(make())
    }
    func testAvecAttente() {
        let e = expectation(description: "fin")
        e.fulfill()
        wait(for: [e], timeout: 1)
    }
    func helperSansTest() {
        _ = 1
    }
    func testAvecParametre(valeur: Int) {
        _ = valeur
    }
    func testAsyncAvecErreurAttendue() async throws {
        let service = make()
        XCTAssertThrowsError(try service.run()) { error in
            _ = error
        }
    }
    func testAvecFulfillment() async {
        let done = expectation(description: "fin")
        Task { done.fulfill() }
        await fulfillment(of: [done], timeout: 1)
    }
    @Test func additionSwiftTesting() {                   // expect: test-without-assertion
        let total = 1 + 1
        _ = total
    }
    @Test func additionAvecExpect() {
        #expect(1 + 1 == 2)
    }
}
