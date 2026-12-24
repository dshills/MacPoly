import PolyCore
import XCTest

final class SearchWordsTests: XCTestCase {
    func testWordsAreFoundInAnyOrder() {
        let hero = "Hero character person hero game rig walk run animated figure"
        XCTAssertTrue(hero.hasWords(of: "hero walk"))
        XCTAssertTrue(hero.hasWords(of: "  WALK   her "))
        XCTAssertFalse(hero.hasWords(of: "hero swim"), "Every word counts.")
        XCTAssertTrue(hero.hasWords(of: ""))
        XCTAssertTrue(hero.hasWords(of: "  "))
        XCTAssertTrue("Café Table".hasWords(of: "table cafe"))
    }
}
