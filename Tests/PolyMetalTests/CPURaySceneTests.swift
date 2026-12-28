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

    func testFiniteFarAtScaledFaceInSharedLeaf() throws {
        // The world-space reciprocal product rounds just above 100.
        // The local triangle intersects exactly at the inclusive endpoint.
        var scene = DocumentSnapshot.makeEmpty()
        let cube = MeshHandle.cube(size: .one)
        scene.meshes[cube.meshID] = cube
        for t in [Transform(scale: [1, 1, 3]), Transform(translation: [8, 0, 10])] {
            let object = SceneObject(name: "Box", collectionID: scene.rootCollectionID,
                                     transform: t, kind: .mesh(.init(meshID: cube.meshID)))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
        }
        scene.collections[scene.rootCollectionID]?.objectIDs = scene.objectOrder
        let rays = try CPURayScene(packet: SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full))
        // In world space 4.9326171875 - 5 * 0.6865234375 = 1.5 exactly.
        // Applying the inverse scale rounds the local origin and direction.
        let closer = SIMD3<Float>(0.125, -0.125, 4.9326171875)
        let axial = SIMD3<Float>(0, -0.0, -0.6865234375)
        XCTAssertEqual(rays.intersect(origin: closer, direction: axial, near: 0, far: 5)?.distance, 5)
        XCTAssertNil(rays.intersect(origin: closer, direction: axial, near: 0, far: Float(5).nextDown))
        // The opposite face is at the near limit for this ray.
        let exitEye = SIMD3<Float>(0.125, -0.125, 1.77734375)
        let exitWay = SIMD3<Float>(0, -0.0, -0.8193359375)
        XCTAssertEqual(rays.intersect(origin: exitEye, direction: exitWay, near: 4, far: 10)?.distance, 4)
        XCTAssertNil(rays.intersect(origin: exitEye, direction: exitWay, near: Float(4).nextUp, far: 10))
        // A simultaneous entry and exit on different axes at t = 4.
        XCTAssertEqual(rays.intersect(origin: [2.5, -0.125, 1.77734375], direction: [-0.5, 0, -0.8193359375],
                                      near: 0, far: .infinity)?.distance, 4)
        let eye = SIMD3<Float>(0.125, -0.125, 83.53125)
        XCTAssertEqual(rays.intersect(origin: [-49.5, -3, 83.53125], direction: [0.5, 0.03125, -0.8203125],
                                      near: 0, far: .infinity)?.distance, 100)
        for d: SIMD3<Float> in [[0, 0, -0.8203125], [0.001, -0.001, -0.8203125]] {
            XCTAssertEqual(rays.intersect(origin: eye, direction: d, near: 0, far: 100)?.distance, 100)
            XCTAssertNil(rays.intersect(origin: eye, direction: d, near: 0, far: Float(100).nextDown))
        }
    }

    func testGrazingRaysClearTheWindowOpening() throws {
        // Three 256 x 256 paths after exiting the glass. Evaluate the lateral
        // coordinate at the back of the frame independently, in Double.
        let paths: [(Int, Float, SIMD3<Float>, SIMD3<Float>)] = [
            (1, -1, [-0.10503976, -0.29676133, 2.0250502], [-0.052924242, -0.2114266, 0.97596]),
            (0,  1, [0.29722786, -0.112796955, 2.0250502], [0.18100195, -0.12005265, 0.97612786]),
            (0, -1, [-0.2885109, 0.03523483, 2.0250502], [-0.60423374, 0.1293376, 0.78624004])
        ]
        for (axis, sign, eye, way) in paths {
            var doc = DocumentSnapshot.makeEmpty()
            let shape = MeshHandle.cube(size: axis == 0 ? [0.7, 2, 0.04] : [0.6, 0.7, 0.04])
            var center = SIMD3<Double>(0, 0, 2.02)
            center[axis] = Double(sign) * 0.65
            let frame = SceneObject(name: "Frame", collectionID: doc.rootCollectionID,
                transform: Transform(translation: center), kind: .mesh(.init(meshID: shape.meshID)))
            doc.meshes[shape.meshID] = shape
            doc.objects[frame.id] = frame
            doc.objectOrder = [frame.id]
            doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
            let scene = try CPURayScene(packet: SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full))
            let back = Double(Float(2.02)) + Double(Float(0.02))
            let edge = Double(Float(0.65)) - Double(Float(0.35))
            let t = (back - Double(eye.z)) / Double(way.z)
            for shift: Float in [0, 0.000001] {
                var origin = eye
                origin[axis] += sign * shift
                let lateral = Double(sign) * (Double(origin[axis]) + t * Double(way[axis]))
                XCTAssertEqual(lateral >= edge, shift > 0)
                XCTAssertEqual(scene.intersect(origin: origin, direction: way, near: 0.00005, far: 1000) != nil,
                               lateral >= edge, "Frame clearance \(edge - lateral)")
            }
        }
    }

    func testObliqueAndParallelRaysAgainstIndependentBoxPlanes() throws {
        let (packet, _) = try scene()
        let rays = try CPURayScene(packet: packet)
        // The unit cube has world half sizes (1, 1.5, 2). Intersect
        // each plane individually, without using a slab or a triangle test.
        let center = SIMD3<Float>(3, 1, -2), half = SIMD3<Float>(1, 1.5, 2)
        func check(_ origin: SIMD3<Float>, _ d: SIMD3<Float>, near: Float = 0, far: Float = 100) {
            var expected: Double?
            let eye = SIMD3<Double>(origin - center), way = SIMD3<Double>(d)
            for axis in 0..<3 where d[axis] != 0 {
                for side in [-1.0, 1.0] {
                    let t = (side * Double(half[axis]) - eye[axis]) / way[axis]
                    guard t >= Double(near), t <= Double(far) else { continue }
                    let p = eye + t * way
                    if (0..<3).allSatisfy({ $0 == axis || abs(p[$0]) <= Double(half[$0]) }) {
                        expected = min(expected ?? t, t)
                    }
                }
            }
            let hit = rays.intersect(origin: origin, direction: d, near: near, far: far)
            if let expected {
                XCTAssertEqual(hit?.distance ?? -1, Float(expected), accuracy: 1e-5, "origin \(origin), ray \(d)")
            } else { XCTAssertNil(hit) }
        }
        for sx: Float in [-1, 1] {
            for sy: Float in [-1, 1] {
                for sz: Float in [-1, 1] {
                    let direction = SIMD3(sx * 0.25, sy * 0.125, sz * 0.5)
                    check(center, direction)
                    check(center - 8 * direction + [0.25, 0, 0], direction)
                    check(center - 8 * direction + [0.25, 0, 0], direction, near: 5)
                    check(center - 8 * direction + [0.25, 0, 0], direction, far: 3)
                    check(center + [0, 5, 0], direction)
                }
            }
        }
        check([4, 1, 5], [-0.0, 0, -1])
        check([4.01, 1, 5], [0, -0.0, -1])
        check([3, 1, 5], [0, 0, -1], near: 5, far: 5)
    }

    func testFilteringRespectsSlotOverridesAndFallsBackBeyondBitSet() throws {
        let solid = MaterialResource(name: "Solid")
        let hole = MaterialResource(name: "Hole", baseColorFactor: .zero, alphaMode: .mask(cutoff: 0.5))
        for slot in [1, 63, 64] {
            let mesh = try MeshHandle.buildFromRaw(positions: [[-1,-1,0], [1,-1,0], [1,1,0], [-1,1,0]],
                faceCornerCounts: [3,3], faceVertexIndices: [0,1,2,0,2,3], faceMaterialSlots: [0,UInt32(slot)]).get().mesh
            var doc = DocumentSnapshot.makeEmpty()
            doc.meshes[mesh.meshID] = mesh
            doc.materials = [solid.id: solid, hole.id: hole]
            for z in [0, 1] {
                var slots = [MaterialID?](repeating: nil, count: slot + 1)
                slots[0] = z == 1 ? solid.id : hole.id
                slots[slot] = z == 1 ? hole.id : solid.id
                let sheet = SceneObject(name: "Sheet", collectionID: doc.rootCollectionID,
                    transform: Transform(translation: [0,0,Double(z)]),
                    kind: .mesh(.init(meshID: mesh.meshID, materialSlots: slots)))
                doc.objects[sheet.id] = sheet
                doc.objectOrder.append(sheet.id)
            }
            doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
            let packet = SceneEvaluator().evaluate(snapshot: doc, quality: .full)
            let full = try CPURayScene(packet: packet)
            let fast = try CPURayScene(packet: packet, filteredMaterials: [hole.id])
            XCTAssertEqual(fast.prototypeCount, 1)
            for x: Float in [-0.5, 0.5] {
                let eye = SIMD3<Float>(x, 0, 3), direction = SIMD3<Float>(0, 0, -1)
                let expected = try XCTUnwrap(full.intersect(origin: eye, direction: direction, near: 0, far: 3) {
                    $0.materialID != hole.id
                })
                var checked = [MaterialID?]()
                let hit = try XCTUnwrap(fast.intersect(origin: eye, direction: direction, near: 0, far: 3) {
                    checked.append($0.materialID)
                    return $0.materialID != hole.id
                })
                XCTAssertEqual(hit.distance, x < 0 ? 3 : 2)
                XCTAssertEqual(hit.materialID, solid.id)
                XCTAssertEqual(hit.pickID, expected.pickID)
                XCTAssertEqual(hit.corners, expected.corners)
                if x < 0 { XCTAssertTrue(checked.contains(hole.id)) }
                if slot < 64 { XCTAssertFalse(checked.contains(solid.id)) }
                XCTAssertNil(full.intersect(origin: eye, direction: direction, near: 0, far: 3) { _ in false })
            }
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
