import PolyCore
import simd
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

    func testNewShapeSuitsItsNeighbors() throws {
        func box(_ size: Double) -> BoundingBox3d { BoundingBox3d(min: .zero, max: SIMD3(size, size, size)) }
        XCTAssertEqual(RestingPlace.scale(for: cube, among: []), 1)
        XCTAssertEqual(RestingPlace.scale(for: cube, among: [cube]), 1, "A second cube is as large as the first")
        XCTAssertEqual(RestingPlace.scale(for: cube, among: [2.7, 1.62, 0.66, 0.86].map(box)), 0.5, "The starter shapes")
        XCTAssertEqual(RestingPlace.scale(for: cube, among: [box(400)]), 1, "It never grows")
        XCTAssertEqual(RestingPlace.scale(for: cube, among: [BoundingBox3d(min: SIMD3(-9, -0.1, -9), max: SIMD3(9, 0, 9))]), 1)
        for kind in [PrimitiveKind.cube(), .plane(), .uvSphere(), .cylinder(), .cone(), .torus(), .circle(), .geoSphere()] {
            let whole = try kind.makeMesh(id: MeshID()).bounds, half = try kind.scaled(by: 0.5).makeMesh(id: MeshID()).bounds
            XCTAssertLessThan(simd_distance((whole.max - whole.min) * 0.5, half.max - half.min), 1e-9, "\(kind)")
        }
    }

    func testFlatPatchStepsBesideASolidButCanRestOnAFloor() {
        let patch = BoundingBox3d(min: [-1, 0, -1], max: [1, 0, 1])
        let block = BoundingBox3d(min: [-1, 0, -1], max: [1, 2, 1])
        let floor = BoundingBox3d(min: [-5, -0.2, -5], max: [5, 0, 5])
        let above = BoundingBox3d(min: [-1, 2, -1], max: [1, 3, 1])
        XCTAssertEqual(RestingPlace.offset(for: patch, among: [floor, above]), .zero)
        XCTAssertEqual(RestingPlace.offset(for: cube, among: [floor, above]), SIMD3(0, 1, 0))
        XCTAssertEqual(RestingPlace.offset(for: patch, among: [floor, block]), SIMD3(2.5, 0, 0))
    }

    func testSmallObjectsAreObstaclesEvenBelowFiveCentimeters() {
        let piece = BoundingBox3d(min: [-0.01, 0, -0.01], max: [0.01, 0.02, 0.01])
        let place = RestingPlace.offset(for: piece, among: [piece])
        XCTAssertGreaterThanOrEqual(place.x, 0.02)
        XCTAssertLessThan(place.x, 0.04)
    }

    func testOneHundredAdditionsStayClearAfterTheNearbySpotsFill() {
        var taken: [BoundingBox3d] = []
        var overlaps = 0
        for _ in 0..<100 {
            let place = RestingPlace.offset(for: cube, among: taken)
            let box = BoundingBox3d(min: cube.min + place, max: cube.max + place)
            if taken.contains(where: {
                box.min.x < $0.max.x && box.max.x > $0.min.x && box.min.z < $0.max.z && box.max.z > $0.min.z
            }) { overlaps += 1 }
            XCTAssertEqual(box.min.y, 0)
            taken.append(box)
        }
        print("PLACEMENT additions=\(taken.count) overlaps=\(overlaps)")
        XCTAssertEqual(overlaps, 0)
        XCTAssertEqual(RestingPlace.offset(for: cube, among: taken), RestingPlace.offset(for: cube, among: taken.reversed()))
    }

    func testRoomLeavesTheMiddleAvailableButDoesNotHideOtherObstacles() {
        let hall = BoundingBox3d(min: SIMD3(-50, 0, -50), max: SIMD3(50, 20, 50))
        XCTAssertEqual(RestingPlace.offset(for: cube, among: [hall]), SIMD3(0, 1, 0))
        XCTAssertEqual(RestingPlace.offset(for: cube, among: [hall, cube]), SIMD3(2.5, 1, 0))
    }
}
