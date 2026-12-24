import PolyCore
import XCTest

final class RestingPlaceTests: XCTestCase {
    private let cube = BoundingBox3d(min: SIMD3(-1, -1, -1), max: SIMD3(1, 1, 1))

    func testShapeStandsOnTheGround() {
        XCTAssertEqual(RestingPlace.offset(for: cube, among: []), SIMD3(0, 1, 0))
        let floor = BoundingBox3d(min: SIMD3(-9, -0.1, -9), max: SIMD3(9, 0, 9))
        XCTAssertEqual(RestingPlace.offset(for: cube, among: [floor]), SIMD3(0, 1, 0), "A floor is there to stand on")
        XCTAssertEqual(RestingPlace.offset(for: .empty, among: []), .zero)
    }

    func testShapesDoNotCutIntoEachOther() {
        var taken: [BoundingBox3d] = []
        for _ in 0..<9 {
            let place = RestingPlace.offset(for: cube, among: taken)
            let box = BoundingBox3d(min: cube.min + place, max: cube.max + place)
            for other in taken {
                let apart = box.min.x >= other.max.x || box.max.x <= other.min.x || box.min.z >= other.max.z || box.max.z <= other.min.z
                XCTAssertTrue(apart, "\(place)")
            }
            XCTAssertEqual(box.min.y, 0)
            taken.append(box)
        }
    }

    func testCrowdedSceneGetsTheMiddle() {
        let hall = BoundingBox3d(min: SIMD3(-50, 0, -50), max: SIMD3(50, 20, 50))
        XCTAssertEqual(RestingPlace.offset(for: cube, among: [hall]), SIMD3(0, 1, 0))
    }
}
