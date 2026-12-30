@testable import PolyCore
import simd
import XCTest

/// One clip that keys every kind of channel.
struct CurveScene {
    var doc = DocumentSnapshot.makeDefault()
    let box: ObjectID, light: ObjectID, camera: ObjectID
    let other = ObjectID()
    let bone = JointID(), rig = SkeletonID(), shape = ShapeKeyID(), clip = ClipID()
    let roughness: TrackID

    static func tick(_ frame: Int) -> Int64 { TimeClock.frameToTicks(frame: frame, fps: 24) }

    init() throws {
        box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        light = try XCTUnwrap(doc.objects.values.first { if case .light = $0.kind { true } else { false } }).id
        camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }).id
        let material = MaterialResource()
        doc.materials[material.id] = material
        doc.skeletons[rig] = SkeletonResource(id: rig, name: "Rig", joints: [JointNode(id: bone, name: "Jaw")])
        var data = try XCTUnwrap(doc.objects[box]?.kind.meshData)
        data.shapeKeys = [ShapeKey(id: shape, name: "Smile")]
        data.materialSlots = [material.id]
        doc.objects[box]?.kind = .mesh(data)
        let source = doc.objects[box]!
        doc.objects[other] = SceneObject(id: other, name: "Other", collectionID: source.collectionID, kind: source.kind)
        doc.objectOrder.append(other)
        func keys(_ values: [KeyframeValue]) -> [Keyframe] {
            values.enumerated().map { Keyframe(tick: Self.tick($0.offset * 12), value: $0.element) }
        }
        let turn = Quatd(axis: SIMD3(0, 0, 1), angleDegrees: 40)
        let vectors: [KeyframeValue] = [.vec3([1, 2, 3]), .vec3([2, 4, 6]), .vec3([4, 4, 4])]
        let scalars: [KeyframeValue] = [.scalar(0.5), .scalar(1), .scalar(0.25)]
        let turns: [KeyframeValue] = [.quat(.identity), .quat(turn), .quat(turn * turn)]
        let targets: [(TrackTarget, [KeyframeValue])] = [
            (.objectTranslation(box), vectors), (.objectRotation(box), turns), (.objectScale(box), vectors),
            (.lightIntensity(light), scalars), (.cameraFocalLength(camera), scalars),
            (.jointTranslation(rig, bone), vectors), (.jointRotation(rig, bone), turns), (.jointScale(rig, bone), vectors),
            (.shapeKeyWeight(box, shape), scalars)
        ]
        doc.clips[clip] = AnimationClip(id: clip, name: "Shot", tracks: targets.map { .init(target: $0.0, keyframes: keys($0.1)) })
        doc.renderSettings.activeClipID = clip
        doc.renderSettings.activeCameraID = camera
        let curve = PropertyCurve(clipID: clip, target: .init(material.id.rawValue, .roughness), keys: keys(scalars))
        roughness = curve.id
        doc.propertyAnimation = PropertyAnimation(curves: [curve])
    }

    func curve(_ target: TrackTarget, in snapshot: DocumentSnapshot? = nil) throws -> AnimationCurve {
        try XCTUnwrap((snapshot ?? doc).animationCurves(clipID: clip).first { $0.target == .track(target) })
    }

    func refs(_ curve: AnimationCurve, _ indices: Int...) -> Set<KeyRef> {
        Set(indices.map { KeyRef(curve: curve.id, key: curve.keys[$0].id) })
    }

    var allRefs: Set<KeyRef> {
        Set(doc.animationCurves(clipID: clip).flatMap { curve in curve.keys.map { KeyRef(curve: curve.id, key: $0.id) } })
    }

    func reduce(_ command: DocumentCommand) throws -> TransactionOutcome {
        try DocumentReducer.apply(command: command, to: doc, selection: doc.defaultInitialSelection).get()
    }

    func edit(_ edit: KeyCurveEdit) throws -> DocumentSnapshot { try reduce(.editCurves(clipID: clip, edit: edit)).snapshot }
}

final class AnimationCurveEditingTests: XCTestCase {
    private let tick = CurveScene.tick

    // MARK: ANIM-05, every channel

    func testEveryChannelMovesInTimeAndValueInOneUndoStep() throws {
        let scene = try CurveScene()
        XCTAssertEqual(scene.doc.animationCurves(clipID: scene.clip).map(\.label),
                       ["Position", "Rotation", "Scale", "Light Intensity", "Focal Length", "Jaw Position", "Jaw Rotation",
                        "Jaw Scale", "Smile Weight", "Roughness"])
        let result = try scene.reduce(.editCurves(clipID: scene.clip, edit: .move(scene.allRefs, ticks: tick(3), value: 0.5, axes: [0])))
        XCTAssertEqual(result.label, "Move Keys")
        XCTAssertEqual(result.inversePatch.previousSnapshot.semanticHash(), scene.doc.semanticHash())
        for (before, after) in zip(scene.doc.animationCurves(clipID: scene.clip), result.snapshot.animationCurves(clipID: scene.clip)) {
            XCTAssertEqual(after.keys.map(\.tick), before.keys.map { $0.tick + tick(3) }, before.label)
            XCTAssertEqual(after.keys.map(\.id), before.keys.map(\.id))
            for (a, b) in zip(before.keys, after.keys) {
                switch (a.value, b.value) {
                case (.vec3(let a), .vec3(let b)): XCTAssertEqual(b, a + SIMD3(0.5, 0, 0))
                case (.scalar(let a), .scalar(let b)):
                    // Weights and roughness stop at one.
                    XCTAssertEqual(b, before.label.contains("Weight") || before.label == "Roughness" ? min(1, a + 0.5) : a + 0.5)
                case (.quat(let a), .quat(let b)):
                    XCTAssertEqual(b.toEulerXYZDegrees().x, a.toEulerXYZDegrees().x + 0.5, accuracy: 1e-9)
                    XCTAssertEqual(b.toEulerXYZDegrees().z, a.toEulerXYZDegrees().z, accuracy: 1e-9)
                default: XCTFail("The kind of value changed.")
                }
            }
        }
        XCTAssertNil(result.snapshot.clips[scene.clip]?.action, "Moving keys adds no action data.")
    }

    func testLockedObjectsAndMissingKeysRefuse() throws {
        var scene = try CurveScene()
        let position = try scene.curve(.objectTranslation(scene.box))
        XCTAssertThrowsError(try scene.edit(.move([.init(curve: position.id, key: KeyID())], ticks: 1, value: 0, axes: [])))
        XCTAssertThrowsError(try scene.edit(.move([], ticks: 1, value: 0, axes: [])))
        XCTAssertThrowsError(try scene.edit(.move(scene.refs(position, 0), ticks: .max, value: 0, axes: [])))
        XCTAssertThrowsError(try scene.edit(.move(scene.refs(position, 0), ticks: 0, value: .nan, axes: [0])))
        XCTAssertThrowsError(try scene.edit(.move(scene.refs(position, 0), ticks: 0, value: 1, axes: [7])))
        XCTAssertThrowsError(try scene.edit(.modifiers(.track(TrackID()), [])))
        scene.doc.objects[scene.box]?.locked = true
        XCTAssertThrowsError(try scene.edit(.move(scene.refs(position, 0), ticks: 1, value: 0, axes: []))) {
            XCTAssertEqual($0 as? PolyCoreError, .objectLocked(scene.box))
        }
        let lamp = try scene.curve(.lightIntensity(scene.light))
        XCTAssertNoThrow(try scene.edit(.move(scene.refs(lamp, 0), ticks: 1, value: 0, axes: [])))
        scene.doc.isReadOnly = true
        XCTAssertNotNil(scene.doc.keyEditRefusal(clipID: scene.clip))
        XCTAssertThrowsError(try scene.doc.applying(.delete(scene.refs(lamp, 0)), clipID: scene.clip))
    }

    // MARK: ANIM-01, time

    func testMovedKeysReplaceOnlyUnselectedKeys() throws {
        let scene = try CurveScene()
        let position = try scene.curve(.objectTranslation(scene.box))
        let moved = try scene.edit(.move(scene.refs(position, 0), ticks: tick(12), value: 0, axes: []))
        XCTAssertEqual(try scene.curve(.objectTranslation(scene.box), in: moved).keys.map(\.id), [position.keys[0].id, position.keys[2].id])
        XCTAssertEqual(scene.doc.keysLost(in: moved, clipID: scene.clip), scene.refs(position, 1))
        // Selected keys pass each other's old places without loss.
        let both = try scene.edit(.move(scene.refs(position, 0, 1), ticks: tick(12), value: 0, axes: []))
        XCTAssertEqual(try scene.curve(.objectTranslation(scene.box), in: both).keys.map(\.id), [position.keys[0].id, position.keys[1].id])
        XCTAssertEqual(scene.doc.keysLost(in: both, clipID: scene.clip), scene.refs(position, 2))
    }

    func testScaledTimeKeepsTheShape() throws {
        let scene = try CurveScene()
        let position = try scene.curve(.objectTranslation(scene.box))
        let key = scene.refs(position, 1).first!
        let bent = try scene.edit(.tangent(key, axis: 1, incoming: false, slope: 6, weight: 0.5, aligned: true))
        let wide = try bent.applying(.scaleTime(scene.refs(position, 0, 1, 2), pivot: tick(0), factor: 2), clipID: scene.clip)
        let keys = try scene.curve(.objectTranslation(scene.box), in: wide).keys
        XCTAssertEqual(keys.map(\.tick), [0, tick(24), tick(48)])
        XCTAssertEqual(keys[1].outTangent?[1], 3)
        for factor in [0, -1, .infinity, .nan] {
            XCTAssertThrowsError(try scene.edit(.scaleTime(scene.refs(position, 0, 1), pivot: 0, factor: factor)))
        }
        XCTAssertThrowsError(try scene.edit(.scaleTime(scene.refs(position, 0, 1), pivot: 0, factor: 1e-12)), "Two keys at one time")
        XCTAssertThrowsError(try scene.edit(.scaleTime(scene.refs(position, 0, 1), pivot: 0, factor: 1e30)))
    }

    func testCommandScalesBothSlopesAtThePivotAndOnlyOnSelectedKeys() throws {
        var scene = try CurveScene()
        let position = try scene.curve(.objectTranslation(scene.box))
        let pivot = try XCTUnwrap(scene.refs(position, 1).first)
        scene.doc = try scene.edit(.tangent(pivot, axis: 0, incoming: true, slope: -3, weight: 0.4, aligned: false))
        scene.doc = try scene.edit(.tangent(pivot, axis: 2, incoming: false, slope: 9, weight: 0.2, aligned: false))
        let original = try scene.curve(.objectTranslation(scene.box)).keys
        let history = TransactionHistory(initialSnapshot: scene.doc)
        let command = DocumentCommand.scaleKeyframes(clipID: scene.clip, keyIDs: [pivot.key], pivotTick: tick(12), factor: 1.5)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let scaled = try scene.curve(.objectTranslation(scene.box), in: history.currentSnapshot).keys
        XCTAssertEqual(scaled[0], original[0])
        XCTAssertEqual(scaled[2], original[2])
        XCTAssertEqual(scaled[1].tick, original[1].tick)
        XCTAssertEqual(scaled[1].inTangent?[0], -2)
        XCTAssertEqual(scaled[1].outTangent?[2], 6)
        XCTAssertEqual(history.currentSnapshot.clips[scene.clip]?.action, scene.doc.clips[scene.clip]?.action)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.clips[scene.clip], scene.doc.clips[scene.clip])
        _ = try history.redo().get()
        XCTAssertEqual(try scene.curve(.objectTranslation(scene.box), in: history.currentSnapshot).keys, scaled)
    }

    func testCommandCollisionReplacementAndMoveKeepTheRightSlopes() throws {
        var scene = try CurveScene()
        let light = try scene.curve(.lightIntensity(scene.light))
        let last = try XCTUnwrap(scene.refs(light, 2).first)
        scene.doc = try scene.edit(.tangent(last, axis: 0, incoming: true, slope: 4, weight: 0.25, aligned: false))
        let original = try scene.curve(.lightIntensity(scene.light)).keys[2]
        let history = TransactionHistory(initialSnapshot: scene.doc)
        func scale(_ replace: Bool) -> DocumentCommand {
            .scaleKeyframes(clipID: scene.clip, keyIDs: [last.key], pivotTick: 0, factor: 0.5, replaceCollisions: replace)
        }
        guard case .failed(.keyframeCollision) = history.commit(command: scale(false)) else {
            return XCTFail("Must refuse replacement unless requested")
        }
        XCTAssertEqual(history.currentSnapshot.clips[scene.clip], scene.doc.clips[scene.clip])
        XCTAssertTrue(history.commit(command: scale(true)).isCommitted)
        let result = try scene.curve(.lightIntensity(scene.light), in: history.currentSnapshot)
        XCTAssertEqual(result.keys.map(\.id), [light.keys[0].id, last.key])
        var expected = original
        expected.tick = tick(12)
        expected.inTangent = [8]
        XCTAssertEqual(result.keys.last, expected)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.clips[scene.clip], scene.doc.clips[scene.clip])
        let moved = try scene.reduce(.moveKeyframes(clipID: scene.clip, keyIDs: [last.key], deltaTicks: -tick(1)))
        expected = original
        expected.tick = tick(23)
        XCTAssertEqual(try scene.curve(.lightIntensity(scene.light), in: moved.snapshot).keys.last, expected)
    }

    func testTimeScaleLeavesRotationMetadataAloneAndRefusesInfiniteSlopes() throws {
        var scene = try CurveScene()
        let metadata = [0.1, 0.2, 0.3, 0.4]
        for target in [TrackTarget.objectRotation(scene.box), .jointRotation(scene.rig, scene.bone)] {
            let index = try XCTUnwrap(scene.doc.clips[scene.clip]?.tracks.firstIndex { $0.target == target })
            scene.doc.clips[scene.clip]?.tracks[index].keyframes[1].inTangent = metadata
            let ref = try XCTUnwrap(scene.refs(scene.curve(target), 1).first)
            let command = try scene.reduce(.scaleKeyframes(clipID: scene.clip, keyIDs: [ref.key], pivotTick: 0, factor: 1.5))
            let editor = try scene.edit(.scaleTime([ref], pivot: 0, factor: 1.5))
            for snapshot in [command.snapshot, editor] {
                let key = try scene.curve(target, in: snapshot).keys[1]
                XCTAssertEqual(key.tick, tick(18))
                XCTAssertEqual(key.inTangent, metadata)
                XCTAssertNil(key.outTangent)
            }
        }
        let ref = try XCTUnwrap(scene.refs(scene.curve(.lightIntensity(scene.light)), 1).first)
        scene.doc = try scene.edit(.tangent(ref, axis: 0, incoming: true, slope: 3, weight: 0.5, aligned: false))
        let tiny = Double.leastNonzeroMagnitude
        XCTAssertThrowsError(try scene.reduce(.scaleKeyframes(clipID: scene.clip, keyIDs: [ref.key], pivotTick: tick(12), factor: tiny)))
        XCTAssertThrowsError(try scene.edit(.scaleTime([ref], pivot: tick(12), factor: tiny)))
    }

    // MARK: ANIM-02, handles

    func testHandlesAlignAndBreak() throws {
        let scene = try CurveScene()
        let position = try scene.curve(.objectTranslation(scene.box))
        let key = scene.refs(position, 1).first!
        let aligned = try scene.edit(.tangent(key, axis: 2, incoming: false, slope: 5, weight: 0.6, aligned: true))
        var curve = try scene.curve(.objectTranslation(scene.box), in: aligned)
        XCTAssertEqual(curve.keys[1].outTangent?[2], 5)
        XCTAssertEqual(curve.keys[1].inTangent?[2], 5)
        XCTAssertEqual(curve.keys[1].interpolation, .cubicHermite)
        XCTAssertEqual(curve.channel?.handles, [.init(keyID: key.key, outgoing: 0.6)])
        let broken = try aligned.applying(.tangent(key, axis: 2, incoming: true, slope: -1, weight: 1.0 / 3, aligned: false), clipID: scene.clip)
        curve = try scene.curve(.objectTranslation(scene.box), in: broken)
        XCTAssertEqual(curve.keys[1].outTangent?[2], 5)
        XCTAssertEqual(curve.keys[1].inTangent?[2], -1)
        XCTAssertEqual(curve.keys[0].interpolation, .cubicHermite, "The incoming handle shapes the segment before the key.")
        let reset = try broken.applying(.tangent(key, axis: 2, incoming: false, slope: 5, weight: 1.0 / 3, aligned: false), clipID: scene.clip)
        XCTAssertNil(reset.clips[scene.clip]?.action, "Default handles store nothing.")
        for (axis, slope, weight) in [(3, 1.0, 0.3), (0, .nan, 0.3), (0, 1, 1.5), (-1, 1, 0.3)] {
            XCTAssertThrowsError(try scene.edit(.tangent(key, axis: axis, incoming: true, slope: slope, weight: weight, aligned: true)))
        }
        let turn = try scene.curve(.objectRotation(scene.box))
        XCTAssertThrowsError(try scene.edit(.tangent(scene.refs(turn, 1).first!, axis: 0, incoming: true, slope: 1, weight: 0.3, aligned: true)))
        XCTAssertThrowsError(try scene.edit(.interpolation(scene.refs(turn, 1), .cubicHermite)))
    }

    func testSmoothSegmentsStartWithoutOvershoot() throws {
        let scene = try CurveScene()
        let smooth = try scene.edit(.interpolation(scene.allRefs, .cubicHermite))
        let position = try scene.curve(.objectTranslation(scene.box), in: smooth)
        XCTAssertEqual(position.keys[1].outTangent, [3, 0, 0], "X keeps rising, Y rests and Z turns.")
        XCTAssertEqual(position.keys[0].outTangent, [0, 0, 0])
        XCTAssertTrue(try scene.curve(.objectRotation(scene.box), in: smooth).keys.allSatisfy { $0.interpolation == .linear })
    }

    func testScaleMayNotCrossZero() throws {
        let scene = try CurveScene()
        for target in [TrackTarget.objectScale(scene.box), .jointScale(scene.rig, scene.bone)] {
            let scale = try scene.curve(target)
            XCTAssertThrowsError(try scene.edit(.move(scene.refs(scale, 0), ticks: 0, value: -2, axes: [0])))
            XCTAssertThrowsError(try scene.edit(.move(scene.refs(scale, 0), ticks: 0, value: -1, axes: [0])))
            XCTAssertThrowsError(try scene.edit(.tangent(scene.refs(scale, 0).first!, axis: 0, incoming: false, slope: -40, weight: 0.33, aligned: false)))
            XCTAssertNoThrow(try scene.edit(.move(scene.refs(scale, 0, 1, 2), ticks: 0, value: -20, axes: [0, 1, 2])), "All keys on one side")
        }
    }

    func testDirectScalarScaleEditRejectsSingularMidpointWithoutChangingHistory() throws {
        let scene = try CurveScene()
        let history = TransactionHistory(initialSnapshot: scene.doc)
        for axis in [AnimatedChannel.scaleX, .scaleY, .scaleZ] {
            func command(_ end: Double) -> DocumentCommand {
                let curve = PropertyCurve(clipID: scene.clip, target: .init(scene.box.rawValue, axis), keys: [
                    .init(tick: 0, value: .scalar(1), interpolation: .linear), .init(tick: 480, value: .scalar(end))])
                return .setPropertyAnimation(.init(curves: [curve]))
            }
            guard case .failed(.scaleCrossesZero) = history.commit(command: command(-1)) else {
                return XCTFail("A scalar scale edit would pass through zero")
            }
            XCTAssertFalse(history.isDirty)
            XCTAssertFalse(history.canUndo)
            XCTAssertTrue(history.commit(command: command(2)).isCommitted)
            _ = try history.undo().get()
        }
    }

    func testScaleValidationIncludesTheFinalModifiedRange() throws {
        let scene = try CurveScene()
        var curve = PropertyCurve(clipID: scene.clip, target: .init(scene.box.rawValue, .scaleX),
                                  keys: [.init(tick: 0, value: .scalar(1)), .init(tick: 480, value: .scalar(3))])
        func change(_ modifiers: [ActionModifier]) -> DocumentCommand {
            curve.channel = .init(trackID: curve.id, modifiers: modifiers)
            return .setPropertyAnimation(.init(curves: [curve]))
        }
        let shift = ActionModifier.affine(scale: 1, offset: -2)
        let limit = ActionModifier.limit(minimum: 0.5, maximum: 4)
        XCTAssertThrowsError(try scene.reduce(change([shift]))) { error in
            guard let problem = error as? PolyCoreError, case .scaleCrossesZero = problem else {
                return XCTFail("Expected a zero-crossing refusal, got \(error)")
            }
        }
        XCTAssertNoThrow(try scene.reduce(change([shift, limit])), "The final clamp keeps the scale positive")
        XCTAssertThrowsError(try scene.reduce(change([limit, shift])))
        XCTAssertNoThrow(try scene.reduce(change([.affine(scale: -2, offset: 0)])))
        curve.keys.removeLast()
        XCTAssertThrowsError(try scene.reduce(change([.affine(scale: 0, offset: 0)])))
        for target in [TrackTarget.objectScale(scene.box), .jointScale(scene.rig, scene.bone)] {
            let scale = try scene.curve(target)
            XCTAssertThrowsError(try scene.edit(.modifiers(scale.id, [shift])))
            let channel = ActionChannel(trackID: scale.id.trackID, modifiers: [shift])
            XCTAssertThrowsError(try scene.reduce(.setAction(clipID: scene.clip, settings: .init(channels: [channel]))))
        }
    }

    func testDirectAndBatchScaleEditsRejectZeroCrossingsForBonesAndObjects() throws {
        let scene = try CurveScene()
        for target in [TrackTarget.jointScale(scene.rig, scene.bone), .objectScale(scene.box)] {
            let curve = try scene.curve(target)
            var bad = curve.keys
            bad[1].value = .vec3([2, -1, 3])
            let track = AnimationTrack(target: target, keyframes: bad)
            let changes: [DocumentCommand] = [
                .insertKeyframe(clipID: scene.clip, target: target, keyframe: bad[1]),
                .setMotionKeys(clipID: scene.clip, tracks: [track]),
                .createClip(clip: .init(name: "Invalid scale", tracks: [track])),
                .updateKeyframeTangents(clipID: scene.clip, keyID: bad[0].id, interpolation: .cubicHermite, outTangent: [-100, 0, 0])
            ]
            for change in changes {
                XCTAssertThrowsError(try scene.reduce(change)) { error in
                    guard let problem = error as? PolyCoreError, case .scaleCrossesZero = problem else {
                        return XCTFail("Expected a zero-crossing refusal, got \(error)")
                    }
                }
            }
            let reflected = bad.map { Keyframe(tick: $0.tick, value: .vec3([-2, 1, 1])) }
            XCTAssertNoThrow(try scene.reduce(.setMotionKeys(clipID: scene.clip, tracks: [.init(target: target, keyframes: reflected)])))
        }
    }

    // MARK: ANIM-07 and ANIM-08, stored settings

    func testEasesFollowTheirKeys() throws {
        let scene = try CurveScene()
        let back = KeyEaseCurve(.back, .easeOut)
        let eased = try scene.edit(.ease(scene.allRefs, back))
        for curve in eased.animationCurves(clipID: scene.clip) { XCTAssertEqual(curve.channel?.eases?.count, 3, curve.label) }
        let position = try scene.curve(.objectTranslation(scene.box))
        let stepped = try eased.applying(.interpolation(scene.refs(position, 0), .step), clipID: scene.clip)
        XCTAssertEqual(try scene.curve(.objectTranslation(scene.box), in: stepped).channel?.eases?.count, 2)
        let deleted = try eased.applying(.delete(scene.refs(position, 1)), clipID: scene.clip)
        XCTAssertEqual(try scene.curve(.objectTranslation(scene.box), in: deleted).channel?.eases?.count, 2)
        let even = try eased.applying(.ease(scene.allRefs, nil), clipID: scene.clip)
        XCTAssertNil(even.clips[scene.clip]?.action)
        XCTAssertNil(even.propertyAnimation?.curves.first?.channel)
        // Older commands drop eases of keys they remove or bend.
        func after(_ command: DocumentCommand) throws -> ActionChannel? {
            let doc = try DocumentReducer.apply(command: command, to: eased, selection: eased.defaultInitialSelection).get().snapshot
            return try scene.curve(.objectTranslation(scene.box), in: doc).channel
        }
        XCTAssertEqual(try after(.deleteKeyframes(clipID: scene.clip, keyIDs: [position.keys[0].id]))?.eases?.count, 2)
        XCTAssertEqual(try after(.updateKeyframeTangents(clipID: scene.clip, keyID: position.keys[0].id, interpolation: .cubicHermite))?.eases?.count, 2)
        XCTAssertNil(try after(.applyTrackEasing(clipID: scene.clip, trackID: position.id.trackID, preset: .linear))?.eases)
    }

    func testPropertyEditsDropHandlesOfDeletedKeys() throws {
        var scene = try CurveScene()
        let curve = try XCTUnwrap(scene.doc.propertyAnimation?.curves.first)
        let ref = KeyRef(curve: .property(curve.id), key: curve.keys[1].id)
        scene.doc = try scene.edit(.tangent(ref, axis: 0, incoming: true, slope: 0, weight: 0.9, aligned: true))
        var animation = try XCTUnwrap(scene.doc.propertyAnimation)
        animation.curves[0].keys.remove(at: 1)
        let next = try scene.reduce(.setPropertyAnimation(animation)).snapshot
        XCTAssertEqual(next.propertyAnimation?.curves[0].keys.count, 2)
        XCTAssertEqual(next.propertyAnimation?.curves[0].channel?.handles, [])
        // A handle that never belonged to a key is still refused.
        animation.curves[0].channel?.handles = [.init(keyID: KeyID())]
        XCTAssertThrowsError(try scene.reduce(.setPropertyAnimation(animation)))
    }

    func testModifiersAndExtrapolation() throws {
        let scene = try CurveScene()
        let position = try scene.curve(.objectTranslation(scene.box)), turn = try scene.curve(.objectRotation(scene.box))
        let list: [ActionModifier] = [.noise(amplitude: 1, hertz: 3, seed: 7), .stepped(ticks: tick(2)), .limit(minimum: -1, maximum: 1)]
        let next = try scene.edit(.modifiers(position.id, list))
        XCTAssertEqual(try scene.curve(.objectTranslation(scene.box), in: next).channel?.modifiers, list)
        XCTAssertThrowsError(try scene.edit(.modifiers(position.id, [.limit(minimum: 2, maximum: 1)])))
        XCTAssertThrowsError(try scene.edit(.modifiers(position.id, [.stepped(ticks: 0)])))
        XCTAssertThrowsError(try scene.edit(.modifiers(position.id, [.noise(amplitude: .nan, hertz: 1, seed: 0)])))
        XCTAssertThrowsError(try scene.edit(.modifiers(position.id, Array(repeating: .stepped(ticks: 1), count: 33))))
        XCTAssertThrowsError(try scene.edit(.modifiers(turn.id, list)))
        XCTAssertNoThrow(try scene.edit(.modifiers(turn.id, [.stepped(ticks: 5)])))
        for mode in TrackExtrapolation.allCases {
            XCTAssertNoThrow(try scene.edit(.extrapolation(position.id, mode)))
            XCTAssertNoThrow(try scene.edit(.extrapolation(.property(scene.roughness), mode)))
            let turned = { try scene.edit(.extrapolation(turn.id, mode)) }
            if mode.worksOnRotation { XCTAssertNoThrow(try turned()) } else { XCTAssertThrowsError(try turned()) }
            let older = { try scene.reduce(.setTrackExtrapolation(clipID: scene.clip, trackID: turn.id.trackID, extrapolation: mode)) }
            if mode.worksOnRotation { XCTAssertNoThrow(try older()) } else { XCTAssertThrowsError(try older()) }
        }
    }

    // MARK: ANIM-04, clipboard

    func testCopyPasteKeepsEveryChannelHandleAndEase() throws {
        var scene = try CurveScene()
        let position = try scene.curve(.objectTranslation(scene.box)), turn = try scene.curve(.objectRotation(scene.box))
        scene.doc = try scene.edit(.tangent(scene.refs(position, 1).first!, axis: 0, incoming: false, slope: 2, weight: 0.7, aligned: true))
        scene.doc = try scene.edit(.ease(scene.refs(turn, 0), .init(.elastic)))
        let copied = try scene.doc.copyingKeys(scene.allRefs, clipID: scene.clip)
        XCTAssertEqual(copied.keyCount, 30)
        XCTAssertEqual(try JSONDecoder().decode(KeyClipboard.self, from: JSONEncoder().encode(copied)), copied)
        let next = try scene.edit(.paste(copied, at: tick(48), onto: nil))
        for (before, after) in zip(scene.doc.animationCurves(clipID: scene.clip), next.animationCurves(clipID: scene.clip)) {
            XCTAssertEqual(after.keys.count, 6, before.label)
            XCTAssertEqual(after.keys.suffix(3).map(\.tick), before.keys.map { $0.tick + tick(48) })
            XCTAssertEqual(Set(after.keys.map(\.id)).count, 6)
        }
        XCTAssertEqual(scene.doc.keysAdded(in: next, clipID: scene.clip).count, 30)
        XCTAssertEqual(try scene.curve(.objectTranslation(scene.box), in: next).channel?.handles.map(\.outgoing), [0.7, 0.7])
        XCTAssertEqual(try scene.curve(.objectRotation(scene.box), in: next).channel?.eases?.count, 2)
        // Pasting over keys replaces those at the same time only.
        let over = try scene.edit(.paste(copied, at: tick(12), onto: nil))
        XCTAssertEqual(try scene.curve(.objectTranslation(scene.box), in: over).keys.count, 4)
    }

    func testPasteOntoAnotherObjectNamesWhatIsLeftOut() throws {
        let scene = try CurveScene()
        let own = scene.allRefs.filter { ref in scene.doc.animationCurves(clipID: scene.clip).contains { $0.id == ref.curve && $0.owner == scene.box.rawValue } }
        let copied = try scene.doc.copyingKeys(own, clipID: scene.clip)
        let next = try scene.edit(.paste(copied, at: 0, onto: scene.other))
        XCTAssertEqual(next.animationCurves(clipID: scene.clip).filter { $0.owner == scene.other.rawValue }.map(\.label),
                       ["Position", "Rotation", "Scale", "Smile Weight"])
        let result = try scene.reduce(.editCurves(clipID: scene.clip, edit: .paste(copied, at: 0, onto: scene.light)))
        XCTAssertEqual(result.snapshot.animationCurves(clipID: scene.clip).filter { $0.owner == scene.light.rawValue }.count, 4)
        let note = try XCTUnwrap(result.diagnostics.first { $0.code == "ANIM_PASTE_SKIPPED" })
        XCTAssertTrue(note.message.contains("Smile Weight"), note.message)
        let everything = try scene.doc.copyingKeys(scene.allRefs, clipID: scene.clip)
        XCTAssertThrowsError(try scene.edit(.paste(everything, at: 0, onto: scene.other)), "Several owners")
        let weight = try scene.doc.copyingKeys(scene.refs(try scene.curve(.shapeKeyWeight(scene.box, scene.shape)), 0), clipID: scene.clip)
        XCTAssertThrowsError(try scene.edit(.paste(weight, at: 0, onto: scene.light))) {
            XCTAssertTrue($0.localizedDescription.contains("Smile"), $0.localizedDescription)
        }
    }

    func testModifierSettingsAreNamedAndPasteByName() throws {
        let scene = try CurveScene()
        var doc = scene.doc
        func add(_ id: ObjectID) throws -> ModifierSpec {
            let made = ModifierSpec(name: "Ripple", kind: .shape(.waves(.init())))
            var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
            data.modifiers.append(made)
            doc.objects[id]?.kind = .mesh(data)
            return made
        }
        let first = try add(scene.box), second = try add(scene.other)
        func target(_ id: ObjectID, _ modifier: ModifierSpec) -> CurveTarget {
            .property(.init(id.rawValue, .modifierNumber, element: modifier.id.rawValue, key: "height"))
        }
        let label = try XCTUnwrap(first.numbers.first { $0.key == "height" }?.label)
        XCTAssertEqual(doc.curveLabel(target(scene.box, first)), "Ripple · \(label)")
        let channel = KeyClipboard.Channel(target: target(scene.box, first), name: "", element: "Ripple", keys: [.init(tick: 0, value: .scalar(1))], handles: [], eases: [])
        XCTAssertEqual(try doc.pasteTarget(channel, onto: scene.other).get(), target(scene.other, second))
    }

    func testClipboardLimitsAndDamage() throws {
        var scene = try CurveScene()
        let many = (0..<20_001).map { Keyframe(tick: Int64($0), value: .vec3([Double($0), 0, 0])) }
        let track = try scene.curve(.objectTranslation(scene.box)).id
        scene.doc.clips[scene.clip]?.tracks[0].keyframes = many
        let refs = Set(many.map { KeyRef(curve: track, key: $0.id) })
        XCTAssertThrowsError(try scene.doc.copyingKeys(refs, clipID: scene.clip))
        let most = refs.subtracting([refs.first!])
        let copied = try scene.doc.copyingKeys(most, clipID: scene.clip)
        XCTAssertEqual(try scene.edit(.paste(copied, at: tick(2000), onto: nil)).clips[scene.clip]?.tracks[0].keyframes.count, 40_001)
        XCTAssertThrowsError(try scene.doc.copyingKeys([], clipID: scene.clip))
        XCTAssertThrowsError(try scene.edit(.paste(.init(channels: []), at: 0, onto: nil)))
        XCTAssertThrowsError(try scene.edit(.paste(copied, at: .max, onto: nil)))
        var damaged = copied
        damaged.channels[0].keys = [Keyframe(tick: 0, value: .vec3([.nan, 0, 0]))]
        XCTAssertThrowsError(try scene.edit(.paste(damaged, at: 0, onto: nil)))
        damaged.channels[0].keys = [Keyframe(tick: 4, value: .vec3(.zero)), Keyframe(tick: 4, value: .vec3(.one))]
        XCTAssertThrowsError(try scene.edit(.paste(damaged, at: 0, onto: nil)))
        damaged.channels[0].keys = [Keyframe(tick: 4, value: .scalar(1))]
        XCTAssertThrowsError(try scene.edit(.paste(damaged, at: 0, onto: nil)))
    }

    func testDeletingEveryKeyRemovesTheCurves() throws {
        let scene = try CurveScene()
        let next = try scene.edit(.delete(scene.allRefs))
        XCTAssertEqual(next.clips[scene.clip]?.tracks.count, 0)
        XCTAssertNil(next.propertyAnimation)
    }

    func testUndoSizeCountsChangedAndRemovedRows() throws {
        let scene = try CurveScene()
        let position = try scene.curve(.objectTranslation(scene.box))
        func bytes(_ edit: KeyCurveEdit) throws -> Int { try scene.reduce(.editCurves(clipID: scene.clip, edit: edit)).estimatedDeltaBytes }
        let one = try bytes(.move(scene.refs(position, 0), ticks: 1, value: 0, axes: []))
        XCTAssertGreaterThan(one, 3 * MemoryLayout<Keyframe>.stride)
        XCTAssertGreaterThan(try bytes(.move(scene.allRefs, ticks: 1, value: 0, axes: [])), one)
        XCTAssertEqual(try bytes(.delete(scene.refs(position, 0, 1, 2))), one)
        XCTAssertEqual(try bytes(.extrapolation(position.id, .cycle)), one)
    }

    // MARK: ANIM-03, camera markers

    func testShotCameraFollowsMarkers() throws {
        var scene = try CurveScene()
        var second = try XCTUnwrap(scene.doc.objects[scene.camera])
        second = SceneObject(name: "Close", collectionID: second.collectionID, kind: second.kind)
        scene.doc.objects[second.id] = second
        scene.doc.objectOrder.append(second.id)
        let markers = [ActionMarker(name: "Beat", tick: tick(20)), ActionMarker(name: "Close", tick: tick(10), camera: second.id),
                       ActionMarker(name: "Wide", tick: tick(30), camera: scene.camera)]
        scene.doc = try scene.reduce(.setMarkers(clipID: scene.clip, markers: markers)).snapshot
        func shot(_ tick: Int64) -> ObjectID? { scene.doc.shotCamera(clipID: scene.clip, tick: tick) }
        XCTAssertEqual(shot(tick(10) - 1), scene.camera)
        XCTAssertEqual(shot(tick(10)), second.id)
        XCTAssertEqual(shot(tick(25)), second.id)
        XCTAssertEqual(shot(tick(30)), scene.camera)
        XCTAssertEqual(scene.doc.shotCamera(clipID: nil, tick: tick(12)), scene.camera)
        let deleted = try scene.reduce(.deleteObjects(objectIDs: [second.id], keepChildren: false)).snapshot
        XCTAssertEqual(deleted.clips[scene.clip]?.action?.markers.map(\.name), ["Beat", "Close", "Wide"])
        XCTAssertNil(deleted.clips[scene.clip]?.action?.markers[1].camera)
        XCTAssertEqual(deleted.shotCamera(clipID: scene.clip, tick: tick(12)), scene.camera)
        XCTAssertThrowsError(try scene.reduce(.setMarkers(clipID: scene.clip, markers: [.init(name: "Box", tick: 0, camera: scene.box)])))
        XCTAssertThrowsError(try scene.reduce(.setMarkers(clipID: scene.clip, markers: [markers[0], markers[0]])))
        XCTAssertThrowsError(try scene.reduce(.setMarkers(clipID: ClipID(), markers: markers)))
        XCTAssertNil(try scene.reduce(.setMarkers(clipID: scene.clip, markers: [])).snapshot.clips[scene.clip]?.action)
    }

    /// Camera settings such as focus are rows of their own, and a drag stops where the setting does.
    func testCameraSettingsAreRowsWithLimits() throws {
        var scene = try CurveScene()
        var camera = try XCTUnwrap(scene.doc.objects[scene.camera]?.kind.cameraData)
        camera.optics.focus = CameraFocus(distance: 2)
        scene.doc.objects[scene.camera]?.kind = .camera(camera)
        let target = AnimatedPath(scene.camera.rawValue, .cameraFocusDistance)
        let curve = PropertyCurve(clipID: scene.clip, target: target, keys: [
            Keyframe(tick: CurveScene.tick(0), value: .scalar(2)), Keyframe(tick: CurveScene.tick(24), value: .scalar(6))
        ])
        scene.doc.propertyAnimation?.curves.append(curve)
        XCTAssertEqual(scene.doc.curveLabel(.property(target)), "Focus Distance")
        let row = try XCTUnwrap(scene.doc.animationCurves(clipID: scene.clip).first { $0.target == .property(target) })
        let last = KeyRef(curve: row.id, key: curve.keys[1].id)
        func moved(by value: Double) throws -> PropertyCurve {
            let edit = DocumentCommand.editCurves(clipID: scene.clip, edit: .move([last], ticks: CurveScene.tick(12), value: value, axes: [0]))
            let next = try DocumentReducer.apply(command: edit, to: scene.doc, selection: .init(), nextRevision: scene.doc.revision + 1).get().snapshot
            return try XCTUnwrap(next.propertyAnimation?.curves.first { $0.id == curve.id })
        }
        let later = try moved(by: 1.5)
        XCTAssertEqual(later.keys.map(\.tick), [CurveScene.tick(0), CurveScene.tick(36)])
        XCTAssertEqual(later.keys[1].value, .scalar(7.5))
        XCTAssertEqual(try moved(by: -50).keys[1].value, .scalar(CameraFocus.distanceRange.lowerBound))
    }
}
