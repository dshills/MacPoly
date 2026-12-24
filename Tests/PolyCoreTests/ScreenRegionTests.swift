import PolyCore
import XCTest
import simd

final class ScreenRegionTests: XCTestCase {
    private typealias P = SIMD2<Double>

    func testBoxLassoAndBrushKnowWhatLiesInside() {
        let box = ScreenRegion(rect: CGRect(x: 10, y: 20, width: 30, height: 40))
        XCTAssertTrue(box.contains(P(25, 40)))
        XCTAssertFalse(box.contains(P(9, 40)) || box.contains(P(25, 61)))

        // A "C" shape: its opening is outside although it lies within the bounds.
        let lasso = ScreenRegion(outline: [P(0, 0), P(30, 0), P(30, 10), P(10, 10), P(10, 20), P(30, 20), P(30, 30), P(0, 30)])
        XCTAssertTrue(lasso.contains(P(5, 15)) && lasso.contains(P(20, 5)) && lasso.contains(P(20, 25)))
        XCTAssertFalse(lasso.contains(P(20, 15)))
        XCTAssertEqual(lasso.spans(y: 5), [0...30])

        let brush = ScreenRegion(brushFrom: P(0, 0), to: P(100, 0), radius: 10)
        XCTAssertTrue(brush.contains(P(50, 9)) && brush.contains(P(-9, 0.1)) && brush.contains(P(109, 0.1)))
        XCTAssertFalse(brush.contains(P(50, 11)) || brush.contains(P(-8, 8)))
        XCTAssertTrue(ScreenRegion(brushFrom: P(5, 5), to: P(5, 5), radius: 4).contains(P(8, 6)))
    }

    func testALassoThatCrossesItselfHasNoHoles() {
        let twice = (0...80).map { i -> P in
            let a = Double(i) / 80 * 4 * .pi, r = 50 - 10 * Double(i) / 80
            return P(100 + r * cos(a), 100 + r * sin(a))
        }
        XCTAssertTrue(ScreenRegion(outline: twice).contains(P(100, 100)))
    }

    func testLongLassosAreThinnedWithoutMoving() {
        let circle = (0..<20_000).map { P(300 + 200 * cos(Double($0) / 20_000 * 2 * .pi), 300 + 200 * sin(Double($0) / 20_000 * 2 * .pi)) }
        let region = ScreenRegion(outline: circle)
        XCTAssertLessThanOrEqual(region.points.count, 512)
        for i in 0..<360 {
            let d = P(cos(Double(i) * .pi / 180), sin(Double(i) * .pi / 180))
            XCTAssertTrue(region.contains(P(300, 300) + 198 * d))
            XCTAssertFalse(region.contains(P(300, 300) + 202 * d))
        }
    }

    func testTrianglesTouchTheRegion() {
        let region = ScreenRegion(rect: CGRect(x: 10, y: 10, width: 10, height: 10))
        XCTAssertTrue(region.intersects(triangle: P(-100, -100), P(200, -100), P(0, 300)), "around it")
        XCTAssertTrue(region.intersects(triangle: P(12, 12), P(13, 12), P(12, 13)), "inside it")
        XCTAssertTrue(region.intersects(triangle: P(0, 15), P(30, 14), P(30, 16)), "across it")
        XCTAssertFalse(region.intersects(triangle: P(0, 0), P(9, 0), P(0, 9)))
        XCTAssertFalse(region.intersects(triangle: P(0, 25), P(9, 9), P(0, 40)))
    }

    func testAddAndSubtract() {
        let a = ObjectID(), b = ObjectID(), c = ObjectID()
        var selection = SelectionState(selectedObjectIDs: [a, b], activeObjectID: b)
        selection.combine(objects: [b, c], .add)
        XCTAssertEqual(selection.selectedObjectIDs, [a, b, c])
        selection.combine(objects: [c], .subtract)
        XCTAssertEqual(selection.selectedObjectIDs, [a, b])
        XCTAssertEqual(selection.activeObjectID, b)
        selection.combine(objects: [c], .replace)
        XCTAssertEqual(selection.selectedObjectIDs, [c])

        var parts = SelectionState(mode: .edit, domain: .vertex, selectedObjectIDs: [a, b], activeObjectID: b, selectedVertexIDs: [1, 2, 3], activeElementID: 2)
        parts.combine(components: [(a, [7]), (b, [2])], .subtract)
        XCTAssertEqual(parts.components(for: b).vertices, [1, 3])
        XCTAssertEqual(parts.components(for: b).active, 1)
        parts.combine(components: [(a, [7, 8])], .add)
        XCTAssertEqual(parts.activeObjectID, a)
        XCTAssertEqual(parts.components(for: b).vertices, [1, 3])
        parts.combine(components: [], .replace)
        XCTAssertEqual(parts.totalComponentCount, 0)
    }
}
