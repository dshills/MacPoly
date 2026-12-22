import XCTest
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyExchange

final class RigHandoffExchangeTests: XCTestCase {
    func testRigBakeTranslatedBindAndUnboundDiagnostic() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        let world = Transform(translation: [0,1,0])
        let goal = SceneObject(name: "Goal", collectionID: doc.rootCollectionID, transform: .identity, kind: .empty)
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.ikConstraints = [.init(endEffectorJointID: rig.joints[2].id, targetObjectID: goal.id, poleTargetPosition: [0,0,-1])]
        let binding = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: world.matrix, skeleton: rig)
        var payload = MeshObjectData(meshID: mesh.meshID, materialSlots: [nil], skinBinding: binding)
        let obj = SceneObject(name: "Arm", collectionID: doc.rootCollectionID, transform: world, kind: .mesh(payload))
        doc.objects = [obj.id: obj, goal.id: goal]
        doc.objectOrder = [obj.id,goal.id]
        let root = doc.rootCollectionID
        doc.collections[root]?.objectIDs = [obj.id,goal.id]
        doc.skeletons[rig.id] = rig
        doc.meshes[mesh.meshID] = mesh
        let clip = AnimationClip(name: "Reach", fps: 24, startFrame: 0, endFrame: 24, tracks: [
            .init(target: .objectTranslation(goal.id), keyframes: [
                .init(tick: 0, value: .vec3([-1,1,0])),
                .init(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: .vec3([1,1,0]))])])
        doc.clips[clip.id] = clip
        let before = doc.semanticHash()
        let report = GLBExporter.preflightGLBExport(snapshot: doc)
        XCTAssertTrue(report.requiredLossCodes.contains(.animation))
        let data = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes)).data
        XCTAssertEqual(before,doc.semanticHash())
        let result = try GLBImporter.importGLB(data: data)
        let shot = DocumentSnapshot.makeDefault()
        let merged = try DocumentReducer.apply(command: result.appendCommand(to: shot),
                                                 to: shot, selection: .init()).get().snapshot
        let remapped = try XCTUnwrap(merged.objects.values.compactMap { $0.kind.meshData?.skinBinding }.first)
        XCTAssertNotNil(merged.skeletons[remapped.skeletonID])
        XCTAssertEqual(merged.clips.count, shot.clips.count + 1)
        let loaded = try XCTUnwrap(result.snapshot.skeletons.values.first)
        for (a,b) in zip(rig.joints,loaded.joints) {
            XCTAssertLessThan(simd_distance(a.inverseBindMatrix.columns.3,b.inverseBindMatrix.columns.3),1e-6)
        }
        let baked = try XCTUnwrap(result.snapshot.clips.values.first)
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: result.snapshot, clipID: baked.id, frame: 0).pose
        let solved = SkinningEvaluator.evaluateSkeleton(loaded, pose: pose)
        XCTAssertEqual(solved.bones.count,3)
        XCTAssertLessThan(simd_distance(try XCTUnwrap(solved.bones.last?.headWorld),[-1,1,0]),1e-4)
        payload.skinBinding?.vertexWeights[mesh.vertices[0].id] = nil
        doc.objects[obj.id]?.kind = .mesh(payload)
        let invalid = GLBExporter.preflightGLBExport(snapshot: doc)
        XCTAssertTrue(invalid.errors.contains { $0.code == "GLB_INVALID_SKIN" })
    }
}

extension RigHandoffExchangeTests {
    func testShapeDriverBakesFromSourceWithoutDeformingRestMesh() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        let key = ShapeKey(name: "Pulse", vertexDeltas: [mesh.vertices[0].id: [0.05,0,0]])
        let object = SceneObject(name:"Morph",collectionID:doc.rootCollectionID,kind:.mesh(
            MeshObjectData(meshID:mesh.meshID,materialSlots:[nil],shapeKeys:[key])))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        let root = doc.rootCollectionID
        doc.collections[root]?.objectIDs = [object.id]
        doc.meshes[mesh.meshID] = mesh
        let take = AnimationClip(name:"Take",fps:24,startFrame:0,endFrame:24)
        doc.clips[take.id] = take
        doc.renderSettings.activeClipID = take.id
        doc.propertyAnimation = .init(drivers:[.init(target:.init(object.id.rawValue,.shapeWeight,element:key.id.rawValue),
                                                       expression:"0.25 + 0.5 * time")])
        let report = GLBExporter.preflightGLBExport(snapshot:doc)
        XCTAssertTrue(report.errors.isEmpty, "\(report.errors)")
        let data = try GLBExporter.exportGLB(snapshot:doc,options:.init(approvedLosses:report.requiredLossCodes)).data
        let loaded = try GLBImporter.importGLB(data:data).snapshot
        let clip = try XCTUnwrap(loaded.clips.values.first)
        let target = try XCTUnwrap(loaded.objects.values.compactMap { $0.kind.meshData?.shapeKeys.first }.first)
        for frame in [0,12,24] {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot:loaded,clipID:clip.id,frame:frame).pose
            XCTAssertEqual(try XCTUnwrap(pose.shapeKeyWeights[target.id]),0.25+Double(frame)/48,accuracy:1e-6)
        }
        doc.propertyAnimation?.drivers[0].expression = "1 / 0"
        XCTAssertFalse(GLBExporter.preflightGLBExport(snapshot:doc).errors.isEmpty)
    }
}
