import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyExchange

/// Every file either holds the copies along the curve or says that it cannot.
final class CurveModifierExportTests: XCTestCase {
    private func scene(moving: Bool = false) throws -> (DocumentSnapshot, host: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty()
        let cube = MeshHandle.cube(size: .one)
        let path = SceneObject(name: "Path", collectionID: doc.rootCollectionID, renderVisible: false, kind: .mesh(.init(meshID: MeshID())))
        let host = SceneObject(name: "Chain", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cube.meshID)))
        let curve = CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([10, 0, 0])])
        let modifier = ModifierSpec(kind: .surface(.curveArray(.init(target: path.id, spacing: .fit, gap: 0.5))))
        doc = try DocumentReducer.apply(command: .batch(commands: [
            .addObject(object: host, mesh: cube), .addGeometry(object: path, source: .curve(curve)),
            .addModifier(objectID: host.id, modifier: modifier)], label: "Set up"), to: doc, selection: .init()).get().snapshot
        if moving {
            let clip = AnimationClip(name: "Move", tracks: [AnimationTrack(target: .objectTranslation(path.id), keyframes: [
                Keyframe(tick: 0, value: .vec3(.zero), interpolation: .linear),
                Keyframe(tick: TimeClock.frameToTicks(frame: 24, fps: 24), value: .vec3([0, 2, 0]), interpolation: .linear)])])
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
        }
        return (doc, host.id)
    }

    func testStaticFilesHoldEveryCopy() throws {
        let (doc, host) = try scene()
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0)
        let shown = try XCTUnwrap(packet.instances.first { $0.objectID == host }.flatMap { packet.meshes[$0.contentKey] })
        XCTAssertEqual(shown.meshHandle.faceCount, 42, "Seven unit cubes with half meter gaps fill ten meters")

        let glb = try importGLB(data: exportGLB(snapshot: doc, options: .init(selectedObjectIDs: [host], approvedLosses: [.lighting])).data).snapshot
        let restored = try XCTUnwrap(glb.meshes.values.first)
        XCTAssertEqual(restored.bounds.min.x, 0, accuracy: 1e-5)
        XCTAssertEqual(restored.bounds.max.x, 10, accuracy: 1e-5)
        XCTAssertEqual(restored.faceCount, shown.triangleCount)

        let usd = try USDExporter.exportUSDA(snapshot: doc, options: .init(selectedObjectIDs: [host])).usdaString
        XCTAssertTrue(usd.contains("def Mesh"))
        let counts = try XCTUnwrap(usd.range(of: "faceVertexCounts = [")).upperBound
        XCTAssertEqual(usd[counts...].prefix { $0 != "]" }.split(separator: ",").count, shown.triangleCount)

        let fbx = FBXExporter(doc, options: .init(selection: [host], convention: .unreal))
        XCTAssertFalse(fbx.report.isBlocked, "\(fbx.report.errors)")
        let points = try XCTUnwrap(fbx.scene.geometries.first).points
        XCTAssertEqual(points.count, 56)
    }

    func testMovingCurveIsNamedAndASinglePoseIsAccepted() throws {
        let (doc, host) = try scene(moving: true)
        let glb = preflightGLBExport(snapshot: doc), usd = USDExporter.preflightUSDExport(snapshot: doc)
        let fbx = FBXExporter(doc, options: .init(convention: .unreal)).report
        for report in [glb, usd, fbx] {
            XCTAssertTrue(report.isBlocked)
            XCTAssertTrue(report.errors.contains { $0.message.contains("target-dependent") }, "\(report.errors)")
        }
        let posed = try exportGLB(snapshot: doc, options: .init(selectedObjectIDs: [host], currentPoseFrame: 12, approvedLosses: [.lighting, .animation])).data
        let mesh = try XCTUnwrap(importGLB(data: posed).snapshot.meshes.values.first)
        XCTAssertEqual((mesh.bounds.min.y + mesh.bounds.max.y) / 2, 1, accuracy: 1e-5)
    }

    func testBlenderSaveNamesTheModifierAndTakesTheAppliedMesh() throws {
        let (doc, host) = try scene()
        let blocked = BlendSave.preflight(snapshot: doc)
        XCTAssertTrue(blocked.isBlocked)
        XCTAssertTrue(blocked.errors.contains { $0.contains("Curve and curve Array") }, "\(blocked.errors)")
        let id = try XCTUnwrap(doc.objects[host]?.kind.meshData?.modifiers.first?.id)
        let applied = try ModifierStackEvaluator.applyThrough(modifierID: id, on: host, snapshot: doc, clipID: nil, frame: 0)
        // A Blender file has no MacPoly curves either, so the guide becomes a mesh.
        let path = try XCTUnwrap(doc.objectOrder.first { $0 != host }), old = try XCTUnwrap(doc.objects[host]?.kind.meshData?.meshID)
        var baked = try DocumentReducer.apply(command: .convertGeometry(objectID: path, duplicate: false), to: doc, selection: .init()).get().snapshot
        baked.meshes[old] = nil
        baked.meshes[applied.mesh.meshID] = applied.mesh
        baked.objects[host]?.kind = .mesh(.init(meshID: applied.mesh.meshID, modifiers: applied.remainingModifiers))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".blend")
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(BlendSave.preflight(snapshot: baked).errors, [])
        _ = try XCTUnwrap(try? BlendSave.write(snapshot: baked, to: url, acceptLosses: true))
        let read = try BlendProject(from: url).convert(acceptLosses: true)
        XCTAssertTrue(read.meshes.values.contains { $0.vertexCount == 56 && $0.faceCount == 42 })
    }
}
