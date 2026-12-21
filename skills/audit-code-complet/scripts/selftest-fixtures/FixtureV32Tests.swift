import XCTest

final class FixtureV32Tests: XCTestCase {
    func testEntry() throws { let entry = make() }       // expect: test-without-assertion:medium
    func testRun() throws { try run() }
}
