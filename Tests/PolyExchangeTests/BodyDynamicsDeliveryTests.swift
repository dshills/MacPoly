import Foundation
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyStorage
import simd
import XCTest

final class BodyDynamicsDeliveryTests: XCTestCase {
    func testPaintedPreviewInsertionAndPinnedDelivery() throws {
        var recipe = StudioCharacter(.kai)
        recipe.motion = .jump
        recipe.fittings.outerwear = .shirt
        recipe.breastDynamics = .init()
        recipe.breastDynamics?.shape.projection = 0.6
        var preview = StudioCharacter.Preview()
        let normal = try preview.prepare(recipe, animated: true)
        let first = try XCTUnwrap(normal.scene.skeletons[normal.skeletonID]).joints.count - 2
        func shares(_ scene: DocumentSnapshot, body: ObjectID) throws -> [Int] {
            let layer = try XCTUnwrap(scene.objects.values.first { $0.garment?.kind == .shirt })
            return try [body, layer.id].flatMap { id -> [Int] in
                let weights = try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding).vertexWeights
                return [first, first+1].map { slot in
                    weights.values.filter { $0.total(of: UInt16(slot)) > 0 }.count
                }
            }
        }
        let full = try shares(normal.scene, body: normal.bodyID)
        XCTAssertTrue(full.allSatisfy { $0 > 0 })
        recipe.breastDynamics?.mask = [.init(side: .left, x: 0, y: 0, radius: 2, value: 0)]
        let left = try preview.prepare(recipe, animated: true)
        let expected = [0, full[1], 0, full[3]]
        XCTAssertEqual(try shares(left.scene, body: left.bodyID), expected)
        let initial = DocumentSnapshot.makeEmpty()
        let inserted = try StudioCharacter.read(recipe.encoded()).make(in: initial)
        let doc = try DocumentReducer.apply(command: inserted.command, to: initial, selection: .init()).get().snapshot
        XCTAssertEqual(try shares(doc, body: inserted.bodyID), expected)
        recipe.breastDynamics?.mask = [.init(side: .both, x: 0, y: 0, radius: 2, value: 0)]
        let pinned = try preview.prepare(recipe, animated: true)
        XCTAssertEqual(try shares(pinned.scene, body: pinned.bodyID), [0,0,0,0])
        let exported = try StudioDelivery.export(pinned.scene, bodyID: pinned.bodyID)
        XCTAssertFalse(exported.data.isEmpty)
        recipe.breastDynamics?.mask = nil
        let restored = try preview.prepare(recipe, animated: true)
        XCTAssertEqual(try shares(restored.scene, body: restored.bodyID), full)
    }

    func testAppendRemapsControlsAndGLBRigAcceptsAnIndependentBake() throws {
        var draft = StudioCharacter(.kai)
        draft.motion = .walk
        draft.fittings.outerwear = .shirt
        draft.breastDynamics = .init()
        let made = try draft.make()
        let original = try XCTUnwrap(made.scene.skeletons[made.skeletonID])
        let copy = try AssetImport(.object(made.bodyID), from: made.scene, path: "Morgan.macpoly",
                                   method: .append, into: made.scene)
        let appended = try DocumentReducer.apply(command: copy.command, to: made.scene, selection: .init()).get().snapshot
        let id = try XCTUnwrap(copy.objectID)
        let duplicate = try XCTUnwrap(appended.objects[id]?.kind.meshData?.skinBinding?.skeletonID)
        let rig = try XCTUnwrap(appended.skeletons[duplicate])
        try rig.validateRig()
        let old = Set(original.joints.map(\.id))
        XCTAssertNotEqual(duplicate, made.skeletonID)
        let bindings = try XCTUnwrap(rig.bodyDynamics)
        XCTAssertEqual(bindings.count, 2)
        for control in bindings {
            XCTAssertFalse(old.contains(control.joint))
            XCTAssertFalse(control.colliders.isEmpty)
            XCTAssertTrue(control.colliders.allSatisfy { !old.contains($0.start) && !old.contains($0.end) })
        }

        let delivery = try StudioDelivery.export(made.scene, bodyID: made.bodyID)
        var scene = try GLBImporter.importGLB(data: delivery.data).snapshot
        let imported = try XCTUnwrap(scene.skeletons.values.first)
        XCTAssertNil(imported.bodyDynamics)
        let leaf = try XCTUnwrap(imported.joints.last)
        let root = try XCTUnwrap(imported.joints.first)
        var take = AnimationClip(name: "Independent take", fps: 30, endFrame: 60)
        let start = root.restLocalTransform.translation
        let keys = [0,15,30,60].map { frame in
            Keyframe(tick: take.tick(atFrame: frame), value: .vec3(start + SIMD3<Double>(frame >= 30 ? 0.12 : 0, 0, 0)),
                     interpolation: .linear)
        }
        take.tracks = [AnimationTrack(target: .jointTranslation(imported.id, root.id), keyframes: keys)]
        scene.clips[take.id] = take
        let command = try DynamicMotion.bakeCommand(in: scene, rigID: imported.id, clipID: take.id,
                                                    joint: leaf.id, settings: .init())
        let output = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        let baked = try XCTUnwrap(output.renderSettings.activeClipID)
        XCTAssertNotEqual(baked, take.id)
        XCTAssertEqual(output.skeletons[imported.id]?.bodyDynamics?.first?.joint, leaf.id)
        for (id, clip) in scene.clips { XCTAssertEqual(output.clips[id], clip) }
        let pose = AnimationEvaluator.evaluate(snapshot: output, clipID: baked, frame: 31)
        XCTAssertGreaterThan(simd_distance(try XCTUnwrap(pose.jointTranslations[leaf.id]), leaf.restLocalTransform.translation), 0.001)
    }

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
        // Removing the supporting top invalidates geometry and the cached
        // response. Reattaching it must restore support with the new joint IDs.
        paint.fittings.outerwear = .none
        let free = try preview.prepare(paint, animated: true)
        let freeRig = try XCTUnwrap(free.scene.skeletons[free.skeletonID])
        let freeControls = try XCTUnwrap(freeRig.bodyDynamics)
        XCTAssertEqual(freeControls.map { $0.settings.support }, [0, 0])
        paint.fittings.outerwear = .shirt
        let refit = try preview.prepare(paint, animated: true)
        let refitted = try XCTUnwrap(refit.scene.skeletons[refit.skeletonID]?.bodyDynamics)
        XCTAssertEqual(refitted.map { $0.settings.support }, [1, 1])
        XCTAssertNotEqual(refitted.map { $0.joint }, freeControls.map { $0.joint })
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
