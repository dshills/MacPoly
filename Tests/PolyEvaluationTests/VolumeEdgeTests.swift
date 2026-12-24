import PolyCore
import PolyEvaluation
import XCTest

final class VolumeEdgeTests: XCTestCase {
    /// Only the cells at the sides that are asked for count, measured against the densest gas of the same frame.
    func testGasIsFoundOnlyAtTheSidesThatAreAskedFor() throws {
        let all = Set(GasSettings.Side.allCases), middle = SIMD3(2, 5, 3)
        let cells: [(GasSettings.Side, SIMD3<Int>)] = [(.left, [0, 5, 3]), (.right, [5, 5, 3]), (.bottom, [2, 0, 3]), (.top, [2, 9, 3]), (.back, [2, 5, 0]), (.front, [2, 5, 7])]
        func made(_ gas: (Int, SIMD3<Int>) -> Double) throws -> VolumeBake {
            try VolumeBake.synthetic(dimensions: [6, 10, 8], frameCount: 2) { frame, q in (gas(frame, SIMD3(Int(q.x * 6), Int(q.y * 10), Int(q.z * 8))), 0, 0) }
        }
        for (side, cell) in cells {
            // One cell at the side holds a quarter of the densest gas, in the second frame only.
            let bake = try made { frame, at in at == middle ? 2 : frame == 1 && at == cell ? 0.5 : 0 }
            XCTAssertEqual(bake.gasAtEdge(openSides: all), [0, 0.25], "\(side)")
            XCTAssertEqual(bake.gasAtEdge(openSides: all.subtracting([side])), [0, 0], "\(side) is not asked for")
        }
        let air = try made { _, _ in 0 }
        XCTAssertEqual(air.gasAtEdge(openSides: all), [0, 0], "Clean air reaches nothing.")
    }
}
