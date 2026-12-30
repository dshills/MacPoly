import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class PortraitNeckTests: XCTestCase {
    // Reproduce the study's ring layout without bundling private portrait assets
    // with the test target. The last triangle stands for a separate eye island.
    private func study() throws -> MeshHandle {
        var points = [SIMD3<Double>](), indices = [UInt32]()
        let columns = 344, rows = 437
        for row in 0..<rows {
            let y = row <= 386 ? 0.12 - Double(row) * 0.23 / 386 : -0.11 - Double(row - 386) * 0.00174
            for col in 0..<columns {
                let angle = Double(col) * 2 * .pi / Double(columns)
                points.append([-0.06 * sin(angle), y, -0.036 - 0.06 * cos(angle)])
                if row + 1 < rows {
                    let v = UInt32(row * columns + col), next = UInt32(row * columns + (col + 1) % columns)
                    indices.append(contentsOf: [v, v + 344, next + 344, next])
                }
            }
        }
        let eye = UInt32(points.count)
        points += [[0,0,0.06], [0.01,0,0.06], [0,0.01,0.06]]
        indices += [eye, eye + 1, eye + 2]
        return try MeshHandle.buildFromRaw(positions: points,
            faceCornerCounts: Array(repeating: 4, count: (rows - 1) * columns) + [3],
            faceVertexIndices: indices).get().mesh
    }

    func testPortraitKeepsCageAndShirtAndFollowsTheMovedRig() throws {
        var recipe = StudioCharacter(.theo)
        recipe.wearsHair = false
        recipe.motion = .walk
        recipe.fittings.outerwear = .shirt
        let origin = SIMD3<Double>(0.55, 0.27, -0.65)
        let made = try recipe.make(at: origin)
        let body = made.bodyID, rig = made.skeletonID, head = ObjectID()
        var scene = made.scene
        let bare = try XCTUnwrap(scene.objects[body]?.kind.meshData)
        let shirt = try XCTUnwrap(scene.objects.values.first { $0.garment?.kind == .shirt })
        let mesh = try study()
        let key = ShapeKey(name: "Brow", weight: 0.75, vertexDeltas: [2: [0,0,0.002]])
        let draft = MeshObjectData(meshID: mesh.meshID, shapeKeys: [key])
        scene.objects[head] = SceneObject(id: head, name: "Study", collectionID: scene.rootCollectionID, kind: .mesh(draft))
        scene.objectOrder.append(head)
        scene.meshes[mesh.meshID] = mesh
        let t = try PortraitNeck.fit(in: &scene, body: body, head: head, rig: rig)
        XCTAssertEqual(scene.objects[head]?.parentID, body)
        XCTAssertEqual(scene.objects[head]?.transform, t)
        XCTAssertEqual(try scene.worldTransform(objectID: head).translation, origin + t.translation)
        XCTAssertEqual(scene.objects[shirt.id], shirt)
        let revised = try XCTUnwrap(scene.objects[body]?.kind.meshData)
        XCTAssertEqual(Array(revised.modifiers.dropFirst()), bare.modifiers)
        XCTAssertEqual(Array(revised.vertexGroups.dropLast()), bare.vertexGroups)
        let data = try XCTUnwrap(scene.objects[head]?.kind.meshData)
        XCTAssertEqual(data.shapeKeys, [key])
        let fitted = try XCTUnwrap(scene.meshes[mesh.meshID])
        XCTAssertEqual(mesh.vertexCount, fitted.vertexCount)
        XCTAssertEqual(mesh.faceCount, fitted.faceCount)
        let binding = try XCTUnwrap(data.skinBinding)
        XCTAssertEqual(binding.skeletonID, rig)
        XCTAssertEqual(binding.vertexWeights.count, mesh.vertexCount)
        let joints = try XCTUnwrap(scene.skeletons[rig]?.joints)
        let skull = try XCTUnwrap(joints.firstIndex { $0.name == "Head" })
        let neck = try XCTUnwrap(joints.firstIndex { $0.name == "Neck" })
        let chest = try XCTUnwrap(joints.firstIndex { $0.name == "Chest" })
        for i in [1, 170 * 344, 370 * 344, mesh.vertexCount - 1] {
            let v = fitted.vertices[i], original = mesh.vertices[i]
            XCTAssertEqual(v.id, original.id)
            XCTAssertEqual(SIMD3<Double>(pgVec3d: v.position), SIMD3<Double>(pgVec3d: original.position))
            XCTAssertEqual(binding.weight(forVertexID: v.id, jointIndex: skull), 1)
        }
        let lip = fitted.vertices[432 * 344 + 172]
        let p = t.matrix.transformPoint(SIMD3<Double>(pgVec3d: lip.position))
        let torso = try XCTUnwrap(scene.meshes[bare.meshID])
        let seam = try XCTUnwrap(revised.vertexGroups.last?.weights)
        let front = try XCTUnwrap(torso.vertices.filter { seam[$0.id] == 0.4 }.max { $0.position.z < $1.position.z })
        XCTAssertLessThan(simd_distance(p, SIMD3<Double>(pgVec3d: front.position)), 0.002)
        for joint in [neck, chest] {
            XCTAssertEqual(binding.weight(forVertexID: lip.id, jointIndex: joint),
                           try XCTUnwrap(bare.skinBinding).weight(forVertexID: front.id, jointIndex: joint), accuracy: 1e-6)
        }
        let evaluator = SceneEvaluator()
        for frame in [0,8] {
            let packet = evaluator.evaluate(snapshot: scene, clipID: made.clipID, frame: frame, quality: .full)
            XCTAssertTrue(packet.diagnostics.isEmpty)
            let host = try XCTUnwrap(packet.instances.first { $0.objectID == body })
            let shown = try XCTUnwrap(packet.meshes[host.contentKey]?.meshHandle)
            XCTAssertTrue(Set(shown.faces.map(\.materialSlot)).isSubset(of: [0, 2, 3, 4, 7, 12]))
            XCTAssertFalse(shown.vertices.contains { seam[$0.id] == 1 })
            XCTAssertTrue(packet.instances.contains { $0.objectID == shirt.id })
            XCTAssertTrue(packet.instances.contains { $0.objectID == head })
        }
        let previous = scene
        XCTAssertThrowsError(try PortraitNeck.fit(in: &scene, body: body, head: head, rig: rig))
        XCTAssertEqual(scene, previous)
    }

    func testFrameUsesWeightedThroatSpanAndKeepsTheGeneratedBandClosed() throws {
        let actor = PortraitNeck.frame(width: 0.10)
        XCTAssertEqual(actor.width, PortraitNeck.frame(width: 0.04).width, accuracy: 1e-8)
        XCTAssertLessThan(actor.width, PortraitNeck.frame(width: 0.11).width)
        XCTAssertLessThan(PortraitNeck.frame(width: 0.11).width, PortraitNeck.frame(width: 0.12).width)
        let made = try actor.make(at: [0.5, 0, 0.25])
        var scene = made.scene
        let mesh = try study()
        let head = ObjectID()
        var deltas = [UInt64: SIMD3<Double>]()
        for v in mesh.vertices[382 * 344 ..< 383 * 344] {
            // A non-centred sculpt. Width must be invariant to translation.
            deltas[v.id] = [0.01 - v.position.x / 3, 0, 0]
        }
        let key = ShapeKey(name: "Neck", weight: 0.5, vertexDeltas: deltas)
        let data = MeshObjectData(meshID: mesh.meshID, shapeKeys: [key])
        scene.objects[head] = SceneObject(id: head, name: "Study", collectionID: scene.rootCollectionID,
                                        childOrder: scene.objectOrder.count, kind: .mesh(data))
        scene.meshes[mesh.meshID] = mesh
        let fitted = try PortraitNeck.frame(in: scene, head: head)
        XCTAssertEqual(fitted.width, actor.width, accuracy: 1e-8)
        let shirt = try XCTUnwrap(scene.objects.values.first { $0.garment?.kind == .shirt })
        let id = try XCTUnwrap(shirt.kind.meshData?.meshID)
        let before = try XCTUnwrap(scene.meshes[id])
        _ = try PortraitNeck.fit(in: &scene, body: made.bodyID, head: head, rig: made.skeletonID, crew: true)
        try PortraitNeck.crewNeck(in: &scene, body: made.bodyID, height: actor.height)
        let after = try XCTUnwrap(scene.meshes[id])
        XCTAssertEqual(scene.objects[shirt.id], shirt)
        XCTAssertEqual(before.faceCount, after.faceCount)
        XCTAssertEqual(before.vertices.map(\.id), after.vertices.map(\.id))
        var moved = 0
        for (a, b) in zip(before.vertices, after.vertices) {
            if SIMD3<Double>(pgVec3d: a.position) == SIMD3<Double>(pgVec3d: b.position) { continue }
            moved += 1
            XCTAssertGreaterThan(a.position.y, actor.height * 0.77)
            XCTAssertLessThan(abs(a.position.x), actor.height * 0.09)
        }
        XCTAssertEqual(moved, 3 * 32)
        XCTAssertEqual(scene.objects[head]?.kind.meshData?.shapeKeys, [key])
    }
}
