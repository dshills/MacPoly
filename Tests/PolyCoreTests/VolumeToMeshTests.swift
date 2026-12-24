import PolyCore
import simd
import XCTest

final class VolumeToMeshTests: XCTestCase {
    /// A soft ball of smoke in a box that is taller than wide, and a crumb in a corner.
    private func ball(radius: Double = 0.6, crumb: Bool = false, flame: Bool = false) throws -> VolumeBake {
        try .synthetic(dimensions: [32, 48, 32], frameCount: 3) { frame, q in
            let p = (q - 0.5) * SIMD3(2, 3, 2), d = simd_length(p) - radius * Double(frame) / 2
            let speck = crumb && simd_length(p - [0.8, 1.3, 0.8]) < 0.08
            let amount = frame > 0 && d < 0 ? min(1, -d * 5) : speck ? 1 : 0
            return (flame ? 0 : amount * 3, 0, flame ? amount : 0)
        }
    }

    private func scene(_ kind: SceneVolume.Kind, _ bake: VolumeBake?) throws -> (DocumentSnapshot, ObjectID) {
        var scene = DocumentSnapshot.makeEmpty()
        let smoke = SceneObject(name: "Plume", collectionID: scene.rootCollectionID, transform: Transform(translation: [1, 2, 3]), kind: .empty,
                                volume: SceneVolume(kind: kind, size: [2, 3, 2]))
        scene.objects[smoke.id] = smoke
        scene.objectOrder.append(smoke.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(smoke.id)
        if let bake { scene.volumeBakes[smoke.id] = bake }
        return (scene, smoke.id)
    }

    func testABallOfSmokeBecomesARoundClosedMesh() throws {
        let mesh = try ball().surface(at: 2, size: [2, 3, 2], kind: .smoke, VolumeToMesh(keep: 0.95, detail: 60, smoothing: 1))
        XCTAssertTrue(try mesh.inspect().get().isWatertight)
        let radii = mesh.vertices.map { simd_length(SIMD3($0.position.x, $0.position.y, $0.position.z)) }
        XCTAssertGreaterThan(radii.min()!, 0.42)
        XCTAssertLessThan(radii.max()!, 0.62)
        XCTAssertLessThan(radii.max()! - radii.min()!, 0.04, "round, although the cells are coarse")
    }

    func testKeepingMoreMakesItLarger() throws {
        let bake = try ball()
        let sizes = try [0.3, 0.7, 0.95].map { keep in try bake.surface(at: 2, size: [2, 3, 2], kind: .smoke, VolumeToMesh(keep: keep)).vertices.map(\.position.y).max()! }
        XCTAssertLessThan(sizes[0], sizes[1])
        XCTAssertLessThan(sizes[1], sizes[2])
    }

    func testCrumbsAreLeftOutAndTheMomentCounts() throws {
        let bake = try ball(crumb: true)
        XCTAssertLessThan(try bake.surface(at: 2, size: [2, 3, 2], kind: .smoke, .init(keep: 0.9, smoothing: 0)).vertices.map(\.position.y).max()!, 0.7)
        func top(_ frame: Double) throws -> Double { try ball().surface(at: frame, size: [2, 3, 2], kind: .smoke).vertices.map(\.position.y).max()! }
        XCTAssertLessThan(try top(1), try top(2))
        XCTAssertEqual(try top(2), try top(9), accuracy: 1e-12, "the last frame holds")
        XCTAssertThrowsError(try ball().surface(at: 0, size: [2, 3, 2], kind: .smoke)) { XCTAssertTrue($0.localizedDescription.contains("no smoke at this frame"), $0.localizedDescription) }
    }

    /// Smoke that fills its box to the brim still gives a closed mesh.
    func testSmokeThatTouchesItsBoxIsClosed() throws {
        let full = try VolumeBake.synthetic(dimensions: [16, 16, 16]) { _, q in (1 + sin(q.x * 40) * cos(q.y * 31 + q.z * 23), 0, 0) }
        for keep in [0.3, 0.6, 0.99] {
            let mesh = try full.surface(at: 0, size: [1, 1, 1], kind: .smoke, .init(keep: keep, detail: 40, smoothing: 0))
            XCTAssertTrue(try mesh.inspect().get().isWatertight)
        }
    }

    func testItJoinsTheSceneInOneStep() throws {
        let (scene, id) = try scene(.smoke, try ball())
        let made = try scene.volumeToMesh(id, at: 2)
        let after = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
        let object = try XCTUnwrap(after.objects[made.objectID])
        XCTAssertEqual(object.name, "Plume Mesh")
        XCTAssertEqual(object.transform, scene.objects[id]?.transform)
        XCTAssertEqual(after.objects[id]?.viewportVisible, false)
        let slot = try XCTUnwrap(object.kind.meshData?.materialSlots.first ?? nil)
        XCTAssertNotNil(after.materials[slot])
        XCTAssertNotNil(after.volumeBakes[id], "the smoke stays, so another moment can follow")
        XCTAssertEqual(try after.volumeToMesh(id, at: 1).command.undoLabel, "Smoke to Mesh")
    }

    func testFlamesShapeFireAndRefusalsSayWhatToDo() throws {
        let (fire, id) = try scene(.fire, try ball(flame: true))
        XCTAssertGreaterThan(try fire.volumeToMesh(id, at: 2).mesh.faceCount, 100)
        let (raw, bare) = try scene(.smoke, nil)
        XCTAssertTrue(raw.refusesVolumeToMesh(bare)?.contains("Bake") == true)
        XCTAssertThrowsError(try fire.volumeToMesh(id, at: 2, .init(keep: 1)))
        XCTAssertThrowsError(try fire.volumeToMesh(id, at: 2, .init(detail: 4)))
    }
}
