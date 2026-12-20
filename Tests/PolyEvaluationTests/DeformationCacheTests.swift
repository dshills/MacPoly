import XCTest
import PolyCore
@testable import PolyEvaluation

final class DeformationCacheTests: XCTestCase {
    func testLastVertexLayersAndModifierInvalidateAtSameRevision() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = MeshHandle.plane(id: data.meshID, width: 8, depth: 8, segX: 32, segZ: 16)
        let last = try XCTUnwrap(mesh.vertices.last?.id)
        data.shapeKeys = [ShapeKey(name: "Tail", weight: 0.5, vertexDeltas: [last: SIMD3(0.05, 0, 0)])]
        let evaluator = SceneEvaluator(mode: .differential)
        func packet(_ source: MeshHandle) throws -> EvaluatedRenderMesh {
            scene.meshes[data.meshID] = source
            scene.objects[id]?.kind = .mesh(data)
            let result = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full)
            XCTAssertFalse(result.hasBlockingErrors)
            XCTAssertEqual(result.stats.replayDifferences, [])
            let instance = try XCTUnwrap(result.instances.first { $0.objectID == id })
            let evaluated = try XCTUnwrap(result.meshes[instance.contentKey])
            XCTAssertEqual(evaluated.evaluatedMeshHash, evaluated.meshHandle.contentHashHex)
            XCTAssertFalse(evaluated.canonicalContentKey.contains(EvaluatedRenderMesh.positionNamespace))
            return evaluated
        }
        let first = try packet(mesh)
        XCTAssertTrue(first.renderCacheKey.hasPrefix(EvaluatedRenderMesh.positionNamespace))
        XCTAssertEqual(first.canonicalContentKey,
                       ModifierStackEvaluator.contentKey(baseMesh: first.meshHandle, modifiers: [], quality: .full)
                       + ":limit=" + String(ModifierStackEvaluator.defaultMaxTriangles))
        let again = try packet(mesh)
        XCTAssertTrue(first.displayMesh === again.displayMesh)
        data.shapeKeys[0].weight = 0.8
        let second = try packet(mesh)
        XCTAssertNotEqual(first.renderCacheKey, second.renderCacheKey)
        XCTAssertNotEqual(first.evaluatedMeshHash, second.evaluatedMeshHash)
        let layer = try mesh.addingUVLayer(name: "Shift", coordinates:
            Array(repeating: SIMD2<Float>(0.7, 0.2), count: mesh.cornerCount)).settingRenderUVLayer(1)
        let third = try packet(layer)
        XCTAssertNotEqual(second.renderCacheKey, third.renderCacheKey)
        XCTAssertEqual(third.displayMesh.vertices[0].uv.x, 0.7)
        let recolored = try layer.addingColorLayer(name: "Paint")
        let fourth = try packet(recolored)
        XCTAssertNotEqual(third.renderCacheKey, fourth.renderCacheKey)
        data.modifiers = [.init(kind: .array(count: 2, offset: SIMD3(10, 0, 0),
                                            rotationDegrees: .zero, scale: SIMD3(repeating: 1)))]
        let stacked = try packet(mesh)
        XCTAssertEqual(stacked.renderCacheKey, stacked.evaluatedMeshHash)
        XCTAssertEqual(stacked.meshHandle.vertexCount, mesh.vertexCount * 2)
        data.modifiers = []
        XCTAssertEqual(try packet(mesh).renderCacheKey, second.renderCacheKey)
    }

    func testJointChangesAndSkinWeightEditsUseFinalPositions() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID])
        var rig = SkeletonResource.makeTwoBoneRig(name: "Rig", origin: .zero, upperLength: 1, lowerLength: 1)
        let evaluator = SceneEvaluator(mode: .differential)
        func key(_ joint: UInt16, _ angle: Double) throws -> String {
            let weights = Dictionary(uniqueKeysWithValues: mesh.vertices.map {
                ($0.id, VertexSkinInfluence(jointIndices: SIMD4(joint, 0, 0, 0), weights: SIMD4(1, 0, 0, 0)))
            })
            data.skinBinding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights)
            rig.poseOverrides[rig.joints[1].id] = Transform(translation: SIMD3(0, 1, 0),
                rotation: Quatd(axis: SIMD3(0, 1, 0), angleDegrees: angle))
            scene.skeletons[rig.id] = rig
            scene.objects[id]?.kind = .mesh(data)
            let result = evaluator.evaluate(snapshot: scene)
            XCTAssertTrue(result.stats.replayDifferences.isEmpty)
            XCTAssertFalse(result.hasBlockingErrors)
            let instance = try XCTUnwrap(result.instances.first { $0.objectID == id })
            let key = try XCTUnwrap(result.meshes[instance.contentKey]?.renderCacheKey)
            XCTAssertTrue(key.hasPrefix(EvaluatedRenderMesh.positionNamespace))
            return key
        }
        let first = try key(1, 10)
        let rotated = try key(1, 30)
        XCTAssertNotEqual(first, rotated)
        XCTAssertNotEqual(try key(0, 30), rotated)
        XCTAssertEqual(try key(1, 10), first)
    }
}
