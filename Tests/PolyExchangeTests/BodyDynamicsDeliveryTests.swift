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

    func testStudioExportsHalfFrameResponsesAndChecksReimport() throws {
        var draft = StudioCharacter(.kai)
        draft.motion = .jump
        draft.fittings.outerwear = .shirt
        draft.breastDynamics = .init()
        draft.breastDynamics?.shape.projection = 0.6
        let made = try draft.make()
        let source = made.scene
        let clip = try XCTUnwrap(source.clips[try XCTUnwrap(made.clipID)])
        let delivery = try StudioDelivery.export(source, bodyID: made.bodyID)
        XCTAssertTrue(delivery.report.contains("half frame"))
        let copy = try GLBImporter.importGLB(data: delivery.data).snapshot
        let imported = try XCTUnwrap(copy.clips.values.first { $0.name == clip.name })
        let before = try XCTUnwrap(source.skeletons[made.skeletonID])
        let after = try XCTUnwrap(copy.skeletons.values.first)
        XCTAssertNil(after.bodyDynamics)
        let controls = try XCTUnwrap(before.bodyDynamics)
        for control in controls {
            let index = try XCTUnwrap(before.joints.firstIndex { $0.id == control.joint })
            let target = after.joints[index].id
            let track = try XCTUnwrap(imported.tracks.first { $0.target == .jointTranslation(after.id, target) })
            XCTAssertGreaterThanOrEqual(track.keyframes.count, 2 * (clip.endFrame - clip.startFrame) + 1)
        }
    }

    func testCroppedAsymmetricMotionAndUnrelatedActiveClip() throws {
        var initial = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(initial.objects.values.first { $0.name == "Cube" })
        let prop = AnimationClip(name: "Prop", fps: 24, endFrame: 6, tracks: [
            AnimationTrack(target: .objectTranslation(cube.id), keyframes: [
                Keyframe(tick: 0, value: .vec3(.zero)),
                Keyframe(tick: TimeClock.frameToTicks(frame: 6, fps: 24), value: .vec3([0, 2, 0]))
            ])
        ])
        initial.clips[prop.id] = prop
        initial.renderSettings.activeClipID = prop.id
        var draft = StudioCharacter(.kai)
        draft.motion = .run
        draft.fittings.outerwear = .shirt
        var dynamics = BreastDynamics()
        dynamics.shape.projection = 0.48
        dynamics.left.frequency = 2.2
        dynamics.right = DynamicBone()
        dynamics.right?.frequency = 6.3
        dynamics.right?.support = 0.65
        draft.breastDynamics = dynamics
        let made = try draft.make(in: initial)
        var source = made.scene
        let rig = try XCTUnwrap(source.skeletons[made.skeletonID])
        let controls = try XCTUnwrap(rig.bodyDynamics)
        XCTAssertEqual(controls.map(\.settings.frequency), [2.2, 6.3])
        let id = try XCTUnwrap(made.clipID)
        let original = try XCTUnwrap(source.clips[id])
        // Keep keys on both sides of the crop. The first exported key must
        // come from frame 3, while the untouched idle keeps its loop boundary.
        source.clips[id]?.startFrame = 3
        source.clips[id]?.endFrame = original.endFrame - 2
        source.clips[id]?.terminalKeyFrame = nil
        let clips = source.clips.values.filter { $0.id != prop.id }
        XCTAssertEqual(clips.count, 2)
        XCTAssertEqual(source.renderSettings.activeClipID, prop.id)
        let studio = try StudioDelivery.export(source, bodyID: made.bodyID)
        var options = GLBExportOptions(approvedLosses: Set(ExchangeLossCode.allCases))
        options.eightBones = true
        let full = try GLBExporter.exportGLB(snapshot: source, options: options)
        for (data, whole) in [(studio.data, false), (full.data, true)] {
            let copy = try GLBImporter.importGLB(data: data).snapshot
            let expected = clips.map(\.name) + (whole ? [prop.name] : [])
            XCTAssertEqual(copy.clips.values.map(\.name).sorted(), expected.sorted())
            XCTAssertEqual(copy.skeletons.count, 1)
            let other = try XCTUnwrap(copy.skeletons.values.first)
            XCTAssertEqual(other.joints.map(\.name), rig.joints.map(\.name))
            try other.validateRig()
            if whole {
                let moved = try XCTUnwrap(copy.objects.values.first { $0.name == cube.name })
                let clip = try XCTUnwrap(copy.clips.values.first { $0.name == prop.name })
                let track = try XCTUnwrap(clip.tracks.first { $0.target == .objectTranslation(moved.id) })
                XCTAssertEqual(track.keyframes.last?.value, .vec3([0, 2, 0]))
            }
            for clip in clips {
                let out = try XCTUnwrap(copy.clips.values.first { $0.name == clip.name })
                let last = (clip.terminalKeyFrame ?? clip.endFrame) - clip.startFrame
                XCTAssertEqual(out.fps, clip.fps)
                XCTAssertEqual(out.terminalKeyFrame ?? out.endFrame, last)
                // Only Studio marks inclusive one-shot playback in the GLB extras.
                if !whole { XCTAssertEqual(out.endFrame, clip.endFrame - clip.startFrame) }
                for control in controls {
                    let index = try XCTUnwrap(rig.joints.firstIndex { $0.id == control.joint })
                    let twin = other.joints[index].id
                    let track = try XCTUnwrap(out.tracks.first { $0.target == .jointTranslation(other.id, twin) })
                    let turn = try XCTUnwrap(out.tracks.first { $0.target == .jointRotation(other.id, twin) })
                    XCTAssertEqual(track.keyframes.count, 2 * last + 1)
                    for (sample, key) in track.keyframes.enumerated() {
                        // Rotation can have extra samples between the half frames.
                        let rotation = try XCTUnwrap(turn.keyframes.first { $0.tick == key.tick })
                        let tick = TimeClock.frameToTicks(frame: 2 * clip.startFrame + sample, fps: 2 * clip.fps)
                        // Half frames pass through Float32 seconds in glTF.
                        XCTAssertLessThanOrEqual(abs(key.tick - (tick - clip.startTick)), 5)
                        let pose = AnimationEvaluator.evaluate(snapshot: source, clipID: clip.id, tick: tick)
                        let point = try XCTUnwrap(pose.jointTranslations[control.joint])
                        let angle = try XCTUnwrap(pose.jointRotations[control.joint])
                        guard case .vec3(let value) = key.value, case .quat(let q) = rotation.value else {
                            return XCTFail("Missing helper transform")
                        }
                        XCTAssertLessThan(q.angularDistanceRadians(to: angle), 1e-5)
                        XCTAssertLessThan(simd_distance(value, point), 1e-5)
                    }
                }
            }
        }
        XCTAssertEqual(source.clips[prop.id], prop)
    }
}
