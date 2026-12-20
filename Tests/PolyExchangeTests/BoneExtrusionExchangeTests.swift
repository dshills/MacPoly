import XCTest
import simd
import PolyCore
import PolyEvaluation
import PolyExchange

final class BoneExtrusionExchangeTests: XCTestCase {
    func testConnectedTranslationIsNotExportedAsDetachedAnimation() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        var rig = SkeletonResource.makeTwoBoneRig()
        let binding = MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
        let child = try rig.extrudeBone(from: rig.joints[0].id, endpoint: .tail, delta: [0.4,0.2,-0.1], name: "Branch")
        let object = SceneObject(name: "Skin", collectionID: doc.rootCollectionID,
            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil], skinBinding: binding)))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        doc.skeletons[rig.id] = rig
        doc.meshes[mesh.meshID] = mesh
        var clip = AnimationClip(name: "Reach", endFrame: 12)
        clip.tracks = [
            .init(target: .jointTranslation(rig.id, child.id), keyframes: [
                .init(tick: 0, value: .vec3([100,0,0])), .init(tick: clip.endTick, value: .vec3([101,0,0]))
            ]),
            .init(target: .jointRotation(rig.id, rig.joints[0].id), keyframes: [
                .init(tick: 0, value: .quat(.identity)),
                .init(tick: clip.endTick, value: .quat(.init(axis: [0,0,1], angleDegrees: 90)))
            ])
        ]
        doc.clips[clip.id] = clip
        let preflight = GLBExporter.preflightGLBExport(snapshot: doc)
        XCTAssertTrue(preflight.informationalNotes.contains { $0.contains("connected heads") })
        let bytes = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: preflight.requiredLossCodes)).data
        let glb = try GLBImporter.importGLB(data: bytes).snapshot
        let coordinates = BVHCoordinates(up: .y, unit: .metres)
        let text = try BVHMotion.encode(doc, skeletonID: rig.id, clipID: clip.id, coordinates: coordinates)
        XCTAssertTrue(text.notes.contains { $0.contains("Connected heads") })
        let bvh = try BVHMotion.decode(text.data, name: "Take", coordinates: coordinates)
        var motion = DocumentSnapshot.makeEmpty()
        motion.skeletons[bvh.skeleton.id] = bvh.skeleton
        motion.clips[bvh.clip.id] = bvh.clip
        for read in [glb,motion] {
            let armature = try XCTUnwrap(read.skeletons.values.first)
            let take = try XCTUnwrap(read.clips.values.first)
            // GLB keeps a terminal key outside the playback interval, BVH starts at one.
            XCTAssertEqual((take.terminalKeyFrame ?? take.endFrame) - take.startFrame, 12)
            for offset in 0...12 {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: read, clipID: take.id,
                                                                       frame: take.startFrame + offset).pose
                let solved = SkinningEvaluator.evaluateSkeleton(armature, pose: pose)
                let branch = try XCTUnwrap(solved.bones.first { $0.name == "Branch" })
                let angle = Double(offset) * .pi / 24
                let expected = SIMD3<Double>(-sin(angle), cos(angle), 0)
                XCTAssertLessThan(simd_distance(branch.headWorld, expected), 0.00001, "sample \(offset), \(take.name)")
            }
        }
    }
}
