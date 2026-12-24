import XCTest
@testable import PolyCore

final class SubjectBoundsTests: XCTestCase {
    private func box(_ center: SIMD3<Double>, _ size: SIMD3<Double>) -> BoundingBox3d { .init(min: center - size / 2, max: center + size / 2) }

    func testACabinIsTheSubjectOfItsClearing() {
        let boards = (0..<40).map { box([0, 0.1 * Double($0), $0 % 2 == 0 ? -2 : 2], [6, 0.1, 0.1]) }
        let trees = [box([-6, 2, 1], [2, 4, 2]), box([6, 2, -1], [2, 4, 2])]
        let ground = box([0, -0.05, 0], [60, 0.1, 60]), hills = (0..<5).map { box([Double($0) * 10 - 20, 3, -40], [10, 6, 10]) }
        let sky = box(.zero, [500, 500, 500])
        let subject = BoundingBox3d.subject(of: boards + trees + [ground, sky] + hills)
        XCTAssertEqual(subject, (boards + trees).reduce(.empty) { $0.union($1) })
    }

    func testAGroundCountsOnlyWhenThereIsNothingElse() {
        let ground = box(.zero, [20, 0, 20]), ball = box([0, 1, 0], [2, 2, 2])
        XCTAssertEqual(BoundingBox3d.subject(of: [ground]), ground)
        XCTAssertEqual(BoundingBox3d.subject(of: [ground, ball]), ball)
        XCTAssertFalse(BoundingBox3d.subject(of: []).isValid)
    }

    func testATableTopAndPiecesFarApartStayInView() {
        let top = box([0, 1, 0], [2, 0.05, 1]), legs = [-0.9, 0.9].map { box([$0, 0.5, 0], [0.1, 1, 0.1]) }
        XCTAssertEqual(BoundingBox3d.subject(of: [top] + legs), ([top] + legs).reduce(.empty) { $0.union($1) })
        let row = (0..<10).map { box([Double($0) * 10, 0, 0], [1, 1, 1]) }
        XCTAssertEqual(BoundingBox3d.subject(of: row), row.reduce(.empty) { $0.union($1) })
    }
}
