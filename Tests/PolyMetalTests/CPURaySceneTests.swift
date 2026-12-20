import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class CPURaySceneTests: XCTestCase {
    private func scene() throws -> (RenderPacket, MaterialID) {
        let cube = MeshHandle.cube(size: .one)
        var doc = DocumentSnapshot.makeEmpty()
        let mat = MaterialResource(name: "Ray")
        let object = SceneObject(name: "Aligned", collectionID: doc.rootCollectionID,
            transform: Transform(translation: SIMD3(3, 1, -2), scale: SIMD3(-2, 3, 4)),
            kind: .mesh(.init(meshID: cube.meshID, materialSlots: [mat.id])))
        doc.materials[mat.id] = mat
        doc.meshes[cube.meshID] = cube
        doc.objects[object.id] = object
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        doc.objectOrder = [object.id]
        return (SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full), mat.id)
    }

    func testNonUniformReflectedSurfaceAndRayInterval() throws {
        let (packet, material) = try scene()
        let rays = try CPURayScene(packet: packet)
        let eye = SIMD3<Float>(3, 1, 5)
        let ray = SIMD3<Float>(0, 0, -1)
        XCTAssertNil(rays.intersect(origin: eye, direction: ray, near: 0, far: 4.99))
        XCTAssertNil(rays.intersect(origin: eye, direction: .zero, near: 0, far: .infinity))
        XCTAssertNil(rays.intersect(origin: SIMD3(8, 1, 5), direction: ray, near: 0, far: .infinity))
        let hit = try XCTUnwrap(rays.intersect(origin: eye, direction: ray, near: 0, far: 5))
        XCTAssertEqual(hit.materialID, material)
        XCTAssertEqual(hit.pickID, packet.instances.first?.pickID)
        XCTAssertEqual(hit.distance, 5, accuracy: 1e-5)
        XCTAssertEqual(hit.normal.z, 1, accuracy: 1e-5)
        XCTAssertEqual(hit.uv.x, 0.5, accuracy: 1e-5)
        XCTAssertEqual(hit.uv.y, 0.5, accuracy: 1e-5)
        let exit = try XCTUnwrap(rays.intersect(origin: eye, direction: ray, near: 5.01, far: 15))
        XCTAssertEqual(exit.distance, 9, accuracy: 1e-5)
        XCTAssertEqual(exit.normal.z, -1, accuracy: 1e-5)
        let side = try XCTUnwrap(rays.intersect(origin: SIMD3(7, 1, -2), direction: SIMD3(-1, 0, 0), near: 0, far: 5))
        XCTAssertEqual(side.normal.x, 1, accuracy: 1e-5)
        XCTAssertEqual(side.distance, 3, accuracy: 1e-5)
        XCTAssertThrowsError(try CPURayScene(packet: packet, isCancelled: { true })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    func testSharedPrototypeManyPlacementsClosestTintAndStablePick() throws {
        let (base, material) = try scene()
        var placements: [RenderPlacement] = []
        for index in 0..<1024 {
            var matrix = matrix_identity_float4x4
            matrix.columns.3.x = Float(index % 32) * -2
            matrix.columns.3.z = Float(index / 32) * -1.5
            placements.append(RenderPlacement(localMatrix: matrix, stableID: UInt64(index),
                color: SIMD4(Float(index % 32) / 32, 1, 0, 1), pickID: UInt32(index + 1)))
        }
        let batch = RenderInstanceBatch(prototype: try XCTUnwrap(base.instances.first),
                                        placements: placements, generation: 1)
        let packet = RenderPacket(documentID: base.documentID, documentRevision: base.documentRevision,
            packetSerial: base.packetSerial, evaluatedTick: base.evaluatedTick, clipID: base.clipID,
            quality: base.quality, cameraPositionWorld: base.cameraPositionWorld, activeCamera: base.activeCamera,
            lights: base.lights, environment: base.environment, meshes: base.meshes, instances: [],
            pickIDToObjectID: [:], materials: base.materials, images: base.images, sceneBounds: base.sceneBounds,
            hasBlockingErrors: false, diagnostics: [], stats: base.stats, evaluatedPose: base.evaluatedPose,
            worldMatrices: base.worldMatrices, instanceBatches: [batch])
        let rays = try CPURayScene(packet: packet)
        XCTAssertEqual(rays.prototypeCount, 1)
        XCTAssertEqual(rays.instanceCount, 1024)
        for index in 0..<32 {
            let eye = SIMD3<Float>(3 + 4 * Float(index), 1, 5)
            let front = try XCTUnwrap(rays.intersect(origin: eye, direction: SIMD3(0, 0, -1), near: 0, far: 300))
            XCTAssertEqual(front.pickID, UInt32(index + 1))
            XCTAssertEqual(front.tint, placements[index].color)
            XCTAssertEqual(front.materialID, material)
            let back = try XCTUnwrap(rays.intersect(origin: eye, direction: SIMD3(0, 0, -1), near: 10, far: 300))
            XCTAssertEqual(back.pickID, UInt32(index + 33))
            XCTAssertEqual(back.distance, 11, accuracy: 1e-5)
        }
    }
}
