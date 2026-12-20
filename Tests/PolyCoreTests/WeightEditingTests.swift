import XCTest
import PolyCore
import simd

final class WeightEditingTests: XCTestCase {
    func testRigUndoPreservesHashAndBinding() throws {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.objectOrder.first)
        var meshData = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        let mesh = try XCTUnwrap(doc.meshes[meshData.meshID])
        var rig = SkeletonResource.makeTwoBoneRig()
        let binding = MeshSkinBinding.computeAutomaticWeights(mesh: mesh,
            meshWorldMatrix: doc.worldMatrix(objectID: id), skeleton: rig)
        meshData.skinBinding = binding
        doc.skeletons[rig.id] = rig
        doc.objects[id]?.kind = .mesh(meshData)
        let history = TransactionHistory(initialSnapshot: doc)
        let before = doc.semanticHash()
        try rig.mirrorBranch(rig.joints[0].id)
        guard case .committed = history.commit(command: .updateSkeleton(skeleton: rig)) else {
            return XCTFail("Mirror commit failed")
        }
        let after = history.currentSnapshot.semanticHash()
        XCTAssertNotEqual(before,after)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),before)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),after)
        XCTAssertEqual(history.currentSnapshot.objects[id]?.kind.meshData?.skinBinding,binding)
    }

    func testWeightTransferNormalizationAndLockedPaint() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        let mesh = MeshHandle.cube()
        let identity = matrix_identity_double4x4
        var binding = MeshSkinBinding(skeletonID: rig.id)
        let influence = VertexSkinInfluence(jointIndices: [0,1,2,0], weights: [0.4,0.5,0.1,0])
        for vertex in mesh.vertices { binding.vertexWeights[vertex.id] = influence }
        rig.rigAuthoring = RigAuthoring(mode: .weight, lockedJoints: [rig.joints[0].id])
        let painted = binding.paintingWeights(mesh: mesh, worldMatrix: identity, jointIndex: 2,
            jointCount: 3, centerWorld: .zero, radiusMeters: 20, strength: 1, mode: .add,
            lockedIndices: rig.lockedWeightIndices)
        XCTAssertEqual(painted.result.affectedVertexCount, mesh.vertexCount)
        XCTAssertTrue(painted.binding.weightReport(mesh: mesh, skeleton: rig).isValid)
        for v in mesh.vertices {
            XCTAssertEqual(painted.binding.weight(forVertexID: v.id, jointIndex: 0), 0.4)
            XCTAssertEqual(painted.binding.weight(forVertexID: v.id, jointIndex: 2), 0.6, accuracy: 1e-5)
        }
        let rejected = painted.binding.paintingWeights(mesh: mesh, worldMatrix: identity, jointIndex: 0,
            jointCount: 3, centerWorld: .zero, radiusMeters: 20, strength: 1, mode: .subtract,
            lockedIndices: rig.lockedWeightIndices)
        XCTAssertEqual(rejected.result.affectedVertexCount,0)
        let source = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: identity, skeleton: rig)
        let result = try binding.transferringWeights(from: source, sourceMesh: mesh, sourceWorld: identity,
                                                    to: mesh, world: identity, skeleton: rig)
        XCTAssertTrue(result.weightReport(mesh: mesh, skeleton: rig).isValid)
        for v in mesh.vertices { XCTAssertEqual(result.weight(forVertexID: v.id, jointIndex: 0), 0.4) }
        var damaged = result
        damaged.vertexWeights[UInt64.max] = influence
        let id = try XCTUnwrap(mesh.vertices.first?.id)
        damaged.vertexWeights[id]?.weights = [0.4,0.1,0.1,0]
        XCTAssertFalse(damaged.weightReport(mesh: mesh, skeleton: rig).isValid)
        let repaired = try damaged.normalized(mesh: mesh, skeleton: rig)
        XCTAssertTrue(repaired.weightReport(mesh: mesh, skeleton: rig).isValid)
        XCTAssertEqual(repaired.weight(forVertexID: id, jointIndex: 0), 0.4)
        damaged.vertexWeights[id] = nil
        XCTAssertThrowsError(try damaged.normalized(mesh: mesh, skeleton: rig))
        let far = Transform(translation: [10,0,0]).matrix
        XCTAssertThrowsError(try binding.transferringWeights(from: source, sourceMesh: mesh, sourceWorld: far,
            to: mesh, world: identity, skeleton: rig, maxDistance: 0.1))
    }
}
