import PolyCore
import PolyEvaluation
import XCTest
import simd

final class StudioDentitionTests: XCTestCase {
    func testChangingMouthRefitsExistingTeethWithoutReplacingTheRig() throws {
        var draft = StudioCharacter(.theo)
        draft.teeth = true
        draft.wearsHair = false
        let graph = try draft.make(animated: false)
        let old = graph.scene
        let body = try XCTUnwrap(old.objects[graph.bodyID]?.kind.meshData)
        let mesh = try XCTUnwrap(old.meshes[body.meshID])
        var face = draft.face
        face[.mouthWidth] = 0.8
        face[.mouthLevel] = -0.7
        let next = try applying(old.faceCommand(face, on: graph.bodyID), to: old)
        let changed = try XCTUnwrap(next.meshes[body.meshID])
        let last = try XCTUnwrap(mesh.vertices.last)
        let after = try XCTUnwrap(changed.vertices.last)
        XCTAssertEqual(after.id, last.id)
        XCTAssertGreaterThan(simd_distance(SIMD3<Double>(pgVec3d: last.position), SIMD3<Double>(pgVec3d: after.position)), 0.001)
        XCTAssertEqual(next.objects[graph.bodyID]?.kind.meshData?.skinBinding, body.skinBinding)
        let restored = try applying(next.faceCommand(draft.face, on: graph.bodyID), to: next)
        let back = try XCTUnwrap(restored.meshes[body.meshID]?.vertices.last)
        XCTAssertLessThan(simd_distance(SIMD3<Double>(pgVec3d: last.position), SIMD3<Double>(pgVec3d: back.position)), 1e-8)
    }

    private func applying(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    func testFittedArchesShareTheHeadAndJawOnBothFaceStyles() throws {
        let thin = FaceShape(.anime, [.mouthWidth: -1, .lips: -1, .mouthLevel: 1, .faceLength: -1, .chin: -1])
        for body in [CharacterBody(.realistic, detail: .medium, hand: nil),
                     CharacterBody(.hero, detail: .medium, face: thin, hand: nil)] {
            let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
            let add = try empty.characterCommand(body, name: "Sam", objectID: id, at: [2, 0, 1], turn: 35,
                                                 blinks: false, moves: .init(moves: []))
            let before = try applying(add.command, to: empty)
            let original = try XCTUnwrap(before.objects[id]?.kind.meshData)
            let oldMesh = try XCTUnwrap(before.meshes[original.meshID])
            let scene = try applying(before.studioDentitionCommand(for: id), to: before)
            let data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
            let mesh = try XCTUnwrap(scene.meshes[data.meshID])
            let binding = try XCTUnwrap(data.skinBinding)
            let head = try XCTUnwrap(scene.skeletons[add.skeletonID]?.joints.firstIndex { $0.name == "Head" })
            let jaw = try XCTUnwrap(data.shapeKeys.first { $0.name == "jawOpen" })
            let control = try XCTUnwrap(data.faceControls.first { $0.name == "Open Mouth" })
            XCTAssertEqual(scene.objectOrder, before.objectOrder)
            XCTAssertEqual(data.meshID, original.meshID)
            XCTAssertEqual(data.shapeKeys.map(\.id), original.shapeKeys.map(\.id))
            XCTAssertEqual(data.faceControls, original.faceControls)
            XCTAssertEqual(binding.skeletonID, add.skeletonID)
            XCTAssertTrue(mesh.validate().isValid)
            XCTAssertEqual(mesh.colorLayers, oldMesh.colorLayers)
            XCTAssertThrowsError(try scene.studioDentitionCommand(for: id))

            let slot = original.materialSlots.count
            XCTAssertEqual(data.materialSlots.count, slot + 1)
            let enamel = try XCTUnwrap(data.materialSlots.last.flatMap { $0 }.flatMap { scene.materials[$0] })
            XCTAssertEqual(enamel.metallicFactor, 0)
            XCTAssertGreaterThan(enamel.baseColorFactor.x, enamel.baseColorFactor.z)
            let added = Set(mesh.vertices.map(\.id)).subtracting(oldMesh.vertices.map(\.id))
            let lower = added.intersection(jaw.vertexDeltas.keys), upper = added.subtracting(lower)
            XCTAssertFalse(upper.isEmpty)
            XCTAssertEqual(lower.count, upper.count)
            XCTAssertTrue(added.allSatisfy { binding.vertexWeights[$0]?.total(of: UInt16(head)) == 1 })
            XCTAssertTrue(lower.allSatisfy { (jaw.vertexDeltas[$0]?.y ?? 0) < 0 })
            XCTAssertTrue(data.shapeKeys.filter { $0.id != jaw.id }.allSatisfy { added.isDisjoint(with: $0.vertexDeltas.keys) })

            // Evaluate the existing face slider in bind space so both styles
            // are viewed from the front, independent of the character's stance.
            for (amount, smile) in [(0.0, false), (0.0, true), (0.5, false), (1.0, false)] {
                var poseScene = try applying(scene.movingFaceControl(control.id, of: id, to: [0, -amount]), to: scene)
                if smile {
                    let grin = try XCTUnwrap(data.faceControls.first { $0.name == "Smile" })
                    poseScene = try applying(poseScene.movingFaceControl(grin.id, of: id, to: [0, 1]), to: poseScene)
                }
                let pose = AnimationEvaluator.evaluate(snapshot: poseScene, clipID: nil, frame: 0)
                XCTAssertEqual(pose.shapeKeyWeights[jaw.id], amount)
                let bent = SkinningEvaluator.deformMesh(baseMesh: mesh, meshWorldMatrix: matrix_identity_double4x4,
                    shapeKeys: data.shapeKeys, skinBinding: nil, evaluatedSkeleton: nil, pose: pose)
                let seen = try visibleEnamel(in: bent, slot: slot)
                let note = "\(body.face.style), jaw \(amount), smile \(smile)"
                if amount == 0 { XCTAssertTrue(seen.isEmpty, note) }
                else { XCTAssertFalse(seen.isDisjoint(with: upper), note) }
                if amount == 1 { XCTAssertFalse(seen.isDisjoint(with: lower), note) }
            }
        }
    }

    /// Probe the projected crowns against all the skin, lips and mouth paint.
    private func visibleEnamel(in mesh: MeshHandle, slot: Int) throws -> Set<UInt64> {
        let surface = try mesh.makeSurfaceIndex().get()
        let faces = mesh.faces.filter { Int($0.materialSlot) == slot }
        let corners = mesh.corners
        let enamel = Dictionary(uniqueKeysWithValues: faces.map { ($0.id, corners[Int($0.cornerStart)].vertexID) })
        let positions = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, SIMD3(pgVec3d: $0.position)) })
        var seen = Set<UInt64>()
        for face in faces {
            let ids = corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map(\.vertexID)
            let center = ids.reduce(SIMD3<Double>.zero) { $0 + positions[$1]! } / Double(ids.count)
            if let hit = surface.raycast(origin: center + [0, 0, 1], direction: [0, 0, -1]),
               let vertex = enamel[hit.faceID] { seen.insert(vertex) }
        }
        return seen
    }

    func testRejectsMissingOrLowPolyFaces() throws {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        XCTAssertThrowsError(try empty.studioDentitionCommand(for: id))
        let add = try empty.characterCommand(.init(), name: "Simple", objectID: id, moves: .init(moves: []))
        let scene = try applying(add.command, to: empty)
        XCTAssertThrowsError(try scene.studioDentitionCommand(for: id))
    }
}
