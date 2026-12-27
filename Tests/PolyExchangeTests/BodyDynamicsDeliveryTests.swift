import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import simd
import XCTest

final class BodyDynamicsDeliveryTests: XCTestCase {
    func testStudioPreviewInsertionAndProjectRoundTrip() throws {
        var draft = StudioCharacter(.kai)
        draft.fittings.outerwear = .blouse
        draft.motion = .walk
        draft.breastDynamics = .init()
        draft.breastDynamics?.shape.projection = 0.52
        draft.breastDynamics?.garmentSupport = 0.45
        var preview = StudioCharacter.Preview()
        let displayed = try preview.prepare(draft, animated: true)
        var paint = draft
        paint.skin = [0.4, 0.3, 0.2]
        let colored = try preview.prepare(paint, animated: true)
        XCTAssertEqual(colored.scene.skeletons[displayed.skeletonID]?.bodyDynamics,
                       displayed.scene.skeletons[displayed.skeletonID]?.bodyDynamics)
        XCTAssertNotEqual(colored.scene.materials, displayed.scene.materials)
        paint.breastDynamics?.garmentSupport = 1
        let restrained = try preview.prepare(paint, animated: true)
        XCTAssertEqual(restrained.scene.skeletons[displayed.skeletonID]?.bodyDynamics?.first?.settings.support, 1)
        let initial = DocumentSnapshot.makeEmpty()
        let made = try draft.make(in: initial)
        let inserted = try DocumentReducer.apply(command: made.command, to: initial, selection: .init()).get().snapshot
        let rig = try XCTUnwrap(inserted.skeletons[made.skeletonID])
        let controls = try XCTUnwrap(rig.bodyDynamics)
        XCTAssertEqual(controls.count, 2)
        XCTAssertEqual(controls[0].settings.support, 0.45)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        let url = temp.appendingPathComponent("Morgan.macpoly")
        _ = try PackageWriter().write(snapshot: inserted, to: url)
        let loaded = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(loaded.semanticHash(), inserted.semanticHash())
        XCTAssertEqual(loaded.skeletons[rig.id]?.bodyDynamics, controls)
        let clip = try XCTUnwrap(inserted.clips[try XCTUnwrap(made.clipID)])
        let before = try XCTUnwrap(displayed.scene.skeletons[displayed.skeletonID]?.bodyDynamics)
        for f in 0...clip.endFrame {
            let a = AnimationEvaluator.evaluate(snapshot: displayed.scene, clipID: displayed.clipID, frame: f)
            let b = AnimationEvaluator.evaluate(snapshot: loaded, clipID: made.clipID, frame: f)
            for k in 0...1 {
                let p = try XCTUnwrap(a.jointTranslations[before[k].joint])
                let q = try XCTUnwrap(b.jointTranslations[controls[k].joint])
                XCTAssertLessThan(simd_distance(p, q), 0.00001, "frame \(f)")
            }
        }
        var bad = rig
        bad.bodyDynamics?[0].joint = JointID()
        XCTAssertThrowsError(try bad.validateRig())
        draft.breastDynamics = nil
        let legacy = try preview.prepare(draft, animated: true)
        XCTAssertNil(legacy.scene.skeletons[legacy.skeletonID]?.bodyDynamics)
        XCTAssertEqual(legacy.scene.skeletons[legacy.skeletonID]?.joints.count, rig.joints.count - 2)
    }
}
