import XCTest
import PolyCore

final class WorkspaceSplitTests: XCTestCase {
    func testMinimumsAndTemporaryCollapseRetainEditor() {
        var split = WorkspaceSplit()
        split.split(.right)
        split.content = .scene
        XCTAssertEqual(split.reservation(width: 785, height: 320).right,0)
        XCTAssertEqual(split.reservation(width: 786, height: 320).right,306)
        XCTAssertEqual(split.reservation(width: 1024, height: 630, uv: true).right,0)
        XCTAssertEqual(split.reservation(width: 1200, height: 630, uv: true).right,342)
        XCTAssertEqual(split.reservation(width: 1200, height: 630, viewportOnly: true).right,0)
        split.resize(.nan, available: 500)
        XCTAssertEqual(split.width,336)
        split.resize(999, available: 456)
        XCTAssertEqual(split.width,450)
        split.split(.below)
        split.resize(-100, available: 450)
        XCTAssertEqual(split.reservation(width: 480, height: 526).below,206)
        XCTAssertEqual(split.reservation(width: 480, height: 525).below,0)
        XCTAssertEqual(split.content,.scene)
        split.split(.right)
        XCTAssertEqual(split.width,450)
        split.join()
        split.join()
        XCTAssertNil(split.edge)
        XCTAssertEqual(split.content,.blank)
        XCTAssertEqual(split.focusRequest,1)
    }

    func testNoReservedSpaceOverlapsMinimumCanvas() {
        for uv in [false,true] {
            let minimum = uv ? 741.0 : 480.0
            for edge in WorkspaceSplit.Edge.allCases {
                var split = WorkspaceSplit()
                split.split(edge)
                for width in stride(from: 470.0, through: 1800, by: 19) {
                    for height in stride(from: 310.0, through: 1200, by: 37) {
                        let r = split.reservation(width: width,height: height,uv: uv)
                        XCTAssertLessThanOrEqual(r.right,max(0,width-minimum))
                        XCTAssertLessThanOrEqual(r.below,max(0,height-320))
                        XCTAssertEqual(r.right*r.below,0)
                    }
                }
            }
        }
    }
}
