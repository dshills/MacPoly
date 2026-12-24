import PolyCore
import simd
import PolyEvaluation
@testable import PolyExchange
import XCTest

/// Files hold the finished shape of the newer modifiers, or name what they leave out.
final class ShapingExportTests: XCTestCase {
    private func scene(_ modifier: ModifierSpec, moving: Bool = false) throws -> (DocumentSnapshot, ObjectID) {
        var doc = DocumentSnapshot.makeEmpty()
        let sheet = try PrimitiveKind.plane(width: 2, depth: 2, segX: 20, segZ: 20).makeMesh(id: MeshID())
        let host = SceneObject(name: "Pond", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: sheet.meshID, modifiers: [modifier], vertexGroups: [VertexGroup(name: "Shore")])))
        doc = try DocumentReducer.apply(command: .addObject(object: host, mesh: sheet), to: doc, selection: .init()).get().snapshot
        if moving {
            let clip = AnimationClip(name: "Move", tracks: [AnimationTrack(target: .objectTranslation(host.id), keyframes: [
                Keyframe(tick: 0, value: .vec3(.zero), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: .vec3([0, 2, 0]), interpolation: .linear)])])
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
        }
        return (doc, host.id)
    }

    private let still = ModifierSpec(kind: .shape(.waves(.init(shape: .rings, height: 0.2, length: 0.8, speed: 0))))

    func testStaticFilesHoldTheShape() throws {
        let (doc, host) = try scene(still)
        let glb = try importGLB(data: exportGLB(snapshot: doc, options: .init(selectedObjectIDs: [host], approvedLosses: [.lighting])).data).snapshot
        let mesh = try XCTUnwrap(glb.meshes.values.first)
        XCTAssertGreaterThan(mesh.bounds.max.y - mesh.bounds.min.y, 0.2)
        let fbx = FBXExporter(doc, options: .init(selection: [host], convention: .unreal))
        XCTAssertFalse(fbx.report.isBlocked, "\(fbx.report.errors)")
        XCTAssertEqual(try XCTUnwrap(fbx.scene.geometries.first).points.count, 441)
        XCTAssertTrue(try USDExporter.exportUSDA(snapshot: doc, options: .init(selectedObjectIDs: [host])).usdaString.contains("def Mesh"))
    }

    func testMovingWavesAreNeverFrozenInSilence() throws {
        var run = still
        run[number: "speed"] = 1
        let (doc, host) = try scene(run, moving: true)
        for report in [preflightGLBExport(snapshot: doc), USDExporter.preflightUSDExport(snapshot: doc), FBXExporter(doc, options: .init(convention: .unreal)).report] {
            XCTAssertTrue(report.errors.contains { $0.message.contains("as time runs") }, "\(report.errors)")
        }
        let posed = try exportGLB(snapshot: doc, options: .init(selectedObjectIDs: [host], currentPoseFrame: 12, approvedLosses: [.lighting, .animation])).data
        let box = try XCTUnwrap(importGLB(data: posed).snapshot.meshes.values.first).bounds
        XCTAssertGreaterThan(box.max.y - box.min.y, 0.2, "one moment keeps its waves")
    }

    /// Clothing on a body that bones bend changes in every frame.
    func testFollowingABentBodyIsNamed() throws {
        var (doc, shirt) = try scene(still)
        let mesh = MeshHandle.cube(), rig = SkeletonResource.makeTwoBoneRig()
        let bone = try XCTUnwrap(rig.joints.last)
        let body = SceneObject(name: "Body", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID,
            skinBinding: .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig))))
        doc.meshes[mesh.meshID] = mesh
        doc.skeletons[rig.id] = rig
        doc.objects[body.id] = body
        doc.objectOrder.append(body.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(body.id)
        let clip = AnimationClip(name: "Bend", tracks: [AnimationTrack(target: .jointRotation(rig.id, bone.id), keyframes: [
            Keyframe(tick: 0, value: .quat(.identity), interpolation: .linear),
            Keyframe(tick: 1000, value: .quat(Quatd(axis: [0, 0, 1], angleRadians: 1)), interpolation: .linear)])])
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        guard case .mesh(var data) = doc.objects[shirt]?.kind else { return XCTFail() }
        data.modifiers = [ModifierSpec(kind: .shape(.follow(.fitted(to: body.id, host: shirt, in: doc))))]
        doc.objects[shirt]?.kind = .mesh(data)
        XCTAssertTrue(preflightGLBExport(snapshot: doc).errors.contains { $0.message.contains("target-dependent") && $0.message.contains("Pond") })
    }

    func testBlenderSaveNamesTheModifier() throws {
        let (doc, _) = try scene(still)
        let report = BlendSave.preflight(snapshot: doc)
        XCTAssertTrue(report.errors.contains { $0.contains("Apply Ripples first") }, "\(report.errors)")
        XCTAssertTrue(report.losses.contains { $0.contains("Vertex groups") }, "\(report.losses)")
    }
}
