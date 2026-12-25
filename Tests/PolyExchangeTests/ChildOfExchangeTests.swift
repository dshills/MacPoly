import XCTest
import PolyCore
import PolyEvaluation
import PolyExchange

final class ChildOfExchangeTests: XCTestCase {
    func testChildOfTargetAndInfluenceExport() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Gripper")
        doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
        let meshID = MeshID()
        doc.meshes[meshID] = MeshHandle.cube(id: meshID)
        let target = SceneObject(name: "Gripper", collectionID: doc.rootCollectionID, kind: .empty)
        let child = ObjectConstraint(kind: .childOf(targetObjectID: target.id))
        let cargo = SceneObject(name: "Cargo", collectionID: doc.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID)), constraints: [child])
        doc.objects = [target.id: target, cargo.id: cargo]
        doc.objectOrder = [cargo.id, target.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        var clip = AnimationClip(name: "Lift", fps: 24, startFrame: 0, endFrame: 24)
        clip.tracks = [AnimationTrack(target: .objectTranslation(target.id), keyframes: [
            .init(tick: 0, value: .vec3(.zero)), .init(tick: clip.endTick, value: .vec3([4,0,0]))
        ])]
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        for keyed in [false, true] {
            if keyed {
                doc.objects[cargo.id]?.constraints[0].influence = 0
                let path = AnimatedPath(cargo.id.rawValue, .constraintInfluence, element: child.id)
                doc.propertyAnimation = PropertyAnimation(curves: [
                    .init(clipID: clip.id, target: path, keys: [
                        .init(tick: 0, value: .scalar(0)), .init(tick: clip.endTick, value: .scalar(1))
                    ])
                ])
            }
            let expected = keyed ? 1.0 : 2.0
            let losses: Set<ExchangeLossCode> = keyed ? [.animation] : []
            let (glb, report) = try GLBExporter.exportGLB(snapshot: doc,
                options: .init(selectedObjectIDs: [cargo.id], approvedLosses: losses))
            XCTAssertTrue(report.informationalNotes.contains { $0.contains("Carried By") })
            let read = try GLBImporter.importGLB(data: glb).snapshot
            let readCargo = try XCTUnwrap(read.objects.values.first { $0.name == "Cargo" })
            XCTAssertTrue(readCargo.constraints.isEmpty)
            let readClip = try XCTUnwrap(read.clips.values.first)
            let packet = SceneEvaluator().evaluate(snapshot: read, clipID: readClip.id, frame: 12)
            XCTAssertEqual(try XCTUnwrap(packet.worldMatrices[readCargo.id])[3].x, expected, accuracy: 1e-5)
            let (usd, _, conversion) = try USDExporter.exportUSDA(snapshot: doc,
                options: .init(selectedObjectIDs: [cargo.id], approvedLosses: losses))
            XCTAssertTrue(conversion.informationalNotes.contains { $0.contains("Carried By") })
            XCTAssertTrue(usd.contains("xformOp:translate.timeSamples"))
            let samples = try ConstrainedMotion.sample(snapshot: doc, clip: clip, objectIDs: [cargo.id], frame: 12)
            XCTAssertEqual(try XCTUnwrap(samples[cargo.id]?.first).transform.translation.x, expected, accuracy: 1e-9)
        }
        var inactive = doc
        inactive.clips = [:]
        inactive.propertyAnimation = nil
        inactive.renderSettings.activeClipID = nil
        inactive.objects[target.id]?.constraints = [
            .init(kind: .orbitAround(targetObjectID: nil, radius: 1, speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))
        ]
        let staticCargo = try ConstrainedMotion.sample(snapshot: inactive, clip: nil, objectIDs: [cargo.id])
        XCTAssertEqual(staticCargo[cargo.id]?.first?.transform, .identity)
        inactive.objects[cargo.id]?.constraints[0].influence = 1
        XCTAssertThrowsError(try ConstrainedMotion.sample(snapshot: inactive, clip: nil, objectIDs: [cargo.id]))
        doc.objects[target.id]?.transform.scale = [2,1,1]
        doc.objects[cargo.id]?.transform.rotation = .fromEulerXYZDegrees([0,0,45])
        for report in [GLBExporter.preflightGLBExport(snapshot: doc, options: .init(currentPoseFrame: 24)),
                       USDExporter.preflightUSDExport(snapshot: doc, options: .init(currentPoseFrame: 24))] {
            XCTAssertTrue(report.isBlocked)
            XCTAssertTrue(report.errors.contains { $0.message.localizedCaseInsensitiveContains("shear") }, "\(report.errors)")
        }
    }
}
