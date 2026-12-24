import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

final class VolumeEdgeTests: XCTestCase {
    /// Only the cells at the sides that are asked for count, measured against the usual densest gas of the bake.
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

    /// The hint is about gas that stays, not about a puff, and not about the last wisps of a fire.
    func testOnlyDenseGasThatStaysCounts() throws {
        // One cell at the left side holds `edge(frame)`, and one in the middle `most(frame)`.
        func stays(frames: Int = 48, fps: Double = 24, _ edge: @escaping (Int) -> Double, most: @escaping (Int) -> Double = { _ in 2 }) throws -> Bool {
            try VolumeBake.synthetic(dimensions: [6, 6, 6], frameCount: frames, fps: fps) { frame, q in
                let at = SIMD3(Int(q.x * 6), Int(q.y * 6), Int(q.z * 6))
                return (at == [0, 3, 3] ? edge(frame) : at == [3, 3, 3] ? most(frame) : 0, 0, 0)
            }.staysAtEdge(openSides: [.left])
        }
        XCTAssertTrue(try stays { (20..<32).contains($0) ? 0.8 : 0 }, "Half a second.")
        XCTAssertFalse(try stays { (20..<31).contains($0) ? 0.8 : 0 }, "One frame less.")
        XCTAssertFalse(try stays { $0 % 12 == 11 ? 0 : 0.8 }, "Again and again, but never for half a second.")
        XCTAssertFalse(try stays { _ in 0.6 }, "Thin haze.")
        XCTAssertFalse(try stays(fps: 48) { (10..<33).contains($0) ? 0.8 : 0 }, "At 48 frames per second 23 of them are too few.")
        XCTAssertTrue(try stays(fps: 48) { (10..<34).contains($0) ? 0.8 : 0 })
        XCTAssertFalse(try stays({ $0 > 30 ? 0.2 : 0 }, most: { $0 > 30 ? 0.2 : 2 }), "The last wisps are the densest gas of their frames.")
        XCTAssertFalse(try stays({ _ in 0 }, most: { _ in 0 }), "Clean air.")
    }

    /// Real bakes: a new smoke and a new fire say nothing, and both do in a box hardly wider than what they rise from.
    func testNewBoxesAreLargeEnoughAndNarrowOnesAreNot() throws {
        for kind in [SceneVolume.Kind.smoke, .fire] {
            for (size, isReached) in [(SceneVolume.defaultSize(for: kind), false), (SIMD3(1.1, 1.43, 1.1), true)] {
                var scene = DocumentSnapshot.makeEmpty()
                let root = scene.rootCollectionID, mesh = MeshHandle.cube(size: [0.5, 0.5, 0.5])
                let coal = SceneObject(name: "Coal", collectionID: root, transform: Transform(translation: [0, 0.275, 0]), kind: .mesh(.init(meshID: mesh.meshID)))
                var object = SceneObject(name: "Volume", collectionID: root, transform: Transform(translation: [0, size.y / 2, 0]), kind: .empty)
                var volume = SceneVolume(kind: kind, size: size)
                volume.simulation?.cells = 48
                volume.simulation?.startFrame = 0
                volume.simulation?.endFrame = 119
                volume.simulation?.emitters = [GasEmitter(objectID: coal.id, for: kind)]
                object.volume = volume
                scene.meshes = [mesh.meshID: mesh]
                scene.objects = [coal.id: coal, object.id: object]
                scene.objectOrder = [coal.id, object.id]
                scene.collections[root]?.objectIDs = scene.objectOrder
                let sides = try XCTUnwrap(volume.simulation).openSides.subtracting([.top])
                XCTAssertEqual(try VolumeRun.bake(object.id, in: scene).staysAtEdge(openSides: sides), isReached, "\(kind) in \(size)")
            }
        }
    }
}
