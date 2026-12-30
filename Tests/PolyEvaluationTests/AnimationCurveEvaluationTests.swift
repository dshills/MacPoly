import PolyCore
import PolyEvaluation
import simd
import XCTest

final class AnimationCurveEvaluationTests: XCTestCase {
    private let second = TimeClock.ticksPerSecond

    private func keys(_ values: [KeyframeValue], _ mode: InterpolationMode = .linear) -> [Keyframe] {
        values.enumerated().map { Keyframe(tick: Int64($0.offset) * second, value: $0.element, interpolation: mode) }
    }

    private struct Scene {
        var doc: DocumentSnapshot
        var clip: AnimationClip
        let box: ObjectID
        func pose(_ seconds: Double) throws -> EvaluatedPose {
            try pose(atTick: TimeClock.secondsToTicks(seconds))
        }
        func pose(atTick tick: Int64) throws -> EvaluatedPose {
            var doc = doc
            doc.clips[clip.id] = clip
            let result = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: clip.id, tick: tick)
            XCTAssertEqual(result.diagnostics.map(\.message), [])
            return result.pose
        }
        func position(_ seconds: Double) throws -> SIMD3<Double> { try XCTUnwrap(pose(seconds).objectTransforms[box]).translation }
        func turn(_ seconds: Double) throws -> Double {
            try turn(atTick: TimeClock.secondsToTicks(seconds))
        }
        func turn(atTick tick: Int64) throws -> Double {
            let q = try XCTUnwrap(pose(atTick: tick).objectTransforms[box]).rotation
            return (2 * atan2(q.z, q.w) * 180 / .pi).remainder(dividingBy: 360)
        }
    }

    private func scene(_ target: (ObjectID) -> TrackTarget, _ keys: [Keyframe]) throws -> Scene {
        let doc = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        return Scene(doc: doc, clip: AnimationClip(name: "Shot", endFrame: 240, tracks: [.init(target: target(box), keyframes: keys)]), box: box)
    }

    private func x(_ value: Double) -> KeyframeValue { .vec3([value, 0, 0]) }

    func testPastedRootKeysFollowOffsetsAndOmittedParentDuringPlayback() throws {
        for scalar in [false, true] {
            var doc = DocumentSnapshot.makeEmpty()
            let parent = SceneObject(name: "Parent", collectionID: doc.rootCollectionID, transform: .init(translation: [10, 0, 0]), kind: .empty)
            let child = SceneObject(name: "Child", collectionID: doc.rootCollectionID, parentID: parent.id, transform: .init(translation: [1, 0, 0]), kind: .empty)
            for item in [parent, child] {
                doc.objects[item.id] = item
                doc.objectOrder.append(item.id)
                doc.collections[doc.rootCollectionID]?.objectIDs.append(item.id)
            }
            var clip = AnimationClip(name: "Move")
            if scalar {
                let curve = PropertyCurve(clipID: clip.id, target: .init(child.id.rawValue, .locationX), keys: keys([.scalar(1), .scalar(3)]))
                doc.propertyAnimation = PropertyAnimation(curves: [curve])
            } else {
                clip.tracks = [.init(target: .objectTranslation(child.id), keyframes: keys([x(1), x(3)]))]
            }
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id

            func pasted(_ ids: [ObjectID], into destination: DocumentSnapshot, offset: Double = 0) throws -> (DocumentSnapshot, ObjectID) {
                let paste = try destination.paste(doc.copyObjects(ids), offset: [offset, 0, 0])
                let after = try DocumentReducer.apply(command: paste.command, to: destination, selection: .init()).get().snapshot
                let copy = try XCTUnwrap(paste.objects.first { after.objects[$0]?.name.hasPrefix("Child") == true })
                return (after, copy)
            }
            func check(_ result: (DocumentSnapshot, ObjectID), from start: Double) throws {
                let (after, copy) = result
                XCTAssertEqual(after.objects[copy]?.transform.translation.x, start)
                for tick in [0, second / 2, second] {
                    let pose = AnimationEvaluator.evaluate(snapshot: after, clipID: after.renderSettings.activeClipID, tick: tick)
                    let transform = try XCTUnwrap(pose.objectTransforms[copy])
                    XCTAssertEqual(transform.translation.x, start + 2 * TimeClock.ticksToSeconds(tick), accuracy: 1e-9)
                }
            }

            try check(pasted([child.id], into: doc, offset: 0.5), from: 1.5)
            try check(pasted([child.id], into: .makeEmpty()), from: 11)
            try check(pasted([child.id], into: .makeEmpty(), offset: 2), from: 13)
            try check(pasted([parent.id], into: .makeEmpty(), offset: 2), from: 1)

            doc.objects[parent.id]?.transform.rotation = Quatd(axis: [0, 0, 1], angleDegrees: 90)
            if scalar {
                XCTAssertThrowsError(try pasted([child.id], into: .makeEmpty()))
            } else {
                let (after, copy) = try pasted([child.id], into: .makeEmpty())
                let pose = AnimationEvaluator.evaluate(snapshot: after, clipID: after.renderSettings.activeClipID, tick: second)
                let rotated = try XCTUnwrap(pose.objectTransforms[copy]).translation
                XCTAssertEqual(rotated.x, 10, accuracy: 1e-9)
                XCTAssertEqual(rotated.y, 3, accuracy: 1e-9)
            }
            doc.objects[parent.id]?.transform.rotation = .identity
            doc.clips[clip.id]?.tracks.append(.init(target: .objectTranslation(parent.id), keyframes: keys([x(10), x(15)])))
            XCTAssertThrowsError(try pasted([child.id], into: .makeEmpty()))
            try check(pasted([parent.id], into: .makeEmpty()), from: 1)
        }
    }

    func testPasteMovesTheFinalModifiedLocationOnlyOnce() throws {
        for scalar in [true, false] {
            var scene = try self.scene({ .objectTranslation($0) }, keys([x(1), x(3)]))
            let modifiers: [ActionModifier] = [.affine(scale: 2, offset: 1), .affine(scale: 3, offset: 2)]
            if scalar {
                scene.clip.tracks = []
                var curve = PropertyCurve(clipID: scene.clip.id, target: .init(scene.box.rawValue, .locationX), keys: keys([.scalar(1), .scalar(3)]))
                curve.channel = .init(trackID: curve.id, modifiers: modifiers + [.limit(minimum: 0, maximum: 17)])
                scene.doc.propertyAnimation = PropertyAnimation(curves: [curve])
            } else {
                scene.clip.action = ActionSettings(channels: [.init(trackID: scene.clip.tracks[0].id, modifiers: modifiers)])
            }
            scene.doc.clips[scene.clip.id] = scene.clip
            scene.doc.renderSettings.activeClipID = scene.clip.id
            let paste = try scene.doc.paste(scene.doc.copyObjects([scene.box]), offset: [0.5, 0, 0])
            let after = try DocumentReducer.apply(command: paste.command, to: scene.doc, selection: .init()).get().snapshot
            let copy = try XCTUnwrap(paste.objects.first)
            for tick in [0, second / 2, second] {
                let pose = AnimationEvaluator.evaluate(snapshot: after, clipID: scene.clip.id, tick: tick)
                let original = try XCTUnwrap(pose.objectTransforms[scene.box]).translation
                let moved = try XCTUnwrap(pose.objectTransforms[copy]).translation
                XCTAssertEqual(moved.x, original.x + 0.5, accuracy: 1e-9)
                XCTAssertEqual(moved.y, original.y, accuracy: 1e-9)
            }
            if !scalar {
                scene.doc.clips[scene.clip.id]?.action?.channels[0].modifiers = [.affine(scale: 0, offset: 1)]
                XCTAssertThrowsError(try scene.doc.paste(scene.doc.copyObjects([scene.box]), offset: [0.5, 0, 0]))
            }
        }
    }

    // MARK: ANIM-07

    func testEasesShapeOneSegmentAndKeepItsEnds() throws {
        for curve in KeyEaseCurve.allCases {
            XCTAssertEqual(curve.value(at: 0), 0)
            XCTAssertEqual(curve.value(at: 1), 1)
            var s = try scene({ .objectTranslation($0) }, keys([x(0), x(10), x(20)]))
            let track = s.clip.tracks[0]
            s.clip.action = ActionSettings(channels: [.init(trackID: track.id, eases: [.init(keyID: track.keyframes[0].id, curve: curve)])])
            XCTAssertEqual(try s.position(0).x, 0)
            XCTAssertEqual(try s.position(1).x, 10)
            XCTAssertEqual(try s.position(0.3).x, 10 * curve.value(at: 0.3), accuracy: 1e-6, curve.displayName)
            XCTAssertEqual(try s.position(1.3).x, 13, accuracy: 1e-6, "The next segment stays even.")
            // Values stay continuous.
            var last = 0.0
            for step in 1...2000 {
                let value = curve.value(at: Double(step) / 2000)
                XCTAssertLessThan(abs(value - last), 0.02, curve.displayName)
                last = value
            }
        }
        let back = KeyEaseCurve(.back, .easeIn), out = KeyEaseCurve(.back, .easeOut)
        XCTAssertLessThan(back.value(at: 0.3), 0)
        XCTAssertGreaterThan(out.value(at: 0.7), 1)
    }

    func testRotationOvershootsItsKey() throws {
        let from = Quatd.identity, to = Quatd(axis: [0, 0, 1], angleDegrees: 90)
        for end in [to, to.negated] {
            var s = try scene({ .objectRotation($0) }, keys([.quat(from), .quat(end)]))
            let track = s.clip.tracks[0]
            s.clip.action = ActionSettings(channels: [.init(trackID: track.id, eases: [.init(keyID: track.keyframes[0].id, curve: .init(.back, .easeOut))])])
            let share = KeyEaseCurve(.back, .easeOut).value(at: 0.7)
            XCTAssertGreaterThan(share, 1)
            XCTAssertEqual(try s.turn(0.7), 90 * share, accuracy: 1e-5)
            XCTAssertEqual(try s.turn(1), 90, accuracy: 1e-9)
        }
    }

    func testRotationAcrossFullTickRange() throws {
        let end = Quatd(axis: [0, 0, 1], angleDegrees: 90)
        var s = try scene({ .objectRotation($0) }, [
            Keyframe(tick: .min, value: .quat(.identity)),
            Keyframe(tick: .max, value: .quat(end.negated))
        ])
        let samples: [(Int64, Double)] = [
            (.min, 0), (.min + 1, 0), (.min / 2, 22.5), (-1, 45), (0, 45), (1, 45),
            (.max / 2, 67.5), (.max - 1, 90), (.max, 90)
        ]
        for (tick, degrees) in samples {
            XCTAssertEqual(try s.turn(atTick: tick), degrees, accuracy: 1e-9, "tick \(tick)")
        }

        s.clip.tracks[0].keyframes[0].interpolation = .step
        XCTAssertEqual(try s.turn(atTick: .max - 1), 0)
        XCTAssertEqual(try s.turn(atTick: .max), 90, accuracy: 1e-9)

        s.clip.tracks[0].keyframes[0].interpolation = .linear
        let track = s.clip.tracks[0]
        s.clip.action = ActionSettings(channels: [
            .init(trackID: track.id, eases: [.init(keyID: track.keyframes[0].id, curve: .init(.cubic, .easeIn))])
        ])
        XCTAssertEqual(try s.turn(atTick: 0), 11.25, accuracy: 1e-9)
    }

    func testRotationOnEitherSideOfAMiddleKey() throws {
        // Moving the middle key by one tick puts the 2^63-tick span on the other side.
        for middle: Int64 in [-1, 0] {
            let s = try scene({ .objectRotation($0) }, [
                Keyframe(tick: .min, value: .quat(.identity)),
                Keyframe(tick: middle, value: .quat(Quatd(axis: [0, 0, 1], angleDegrees: 90))),
                Keyframe(tick: .max, value: .quat(.identity))
            ])
            XCTAssertEqual(try s.turn(atTick: .min / 2), 45, accuracy: 1e-9)
            for tick in (middle - 1)...(middle + 1) {
                XCTAssertEqual(try s.turn(atTick: tick), 90, accuracy: 1e-9)
            }
            XCTAssertEqual(try s.turn(atTick: .max / 2), 45, accuracy: 1e-9)
        }
    }

    func testRotationRetainsAdjacentTicksNearBothLimits() throws {
        for start: Int64 in [.min, -2, .max - 4] {
            let s = try scene({ .objectRotation($0) }, [
                Keyframe(tick: start, value: .quat(.identity)),
                Keyframe(tick: start + 4, value: .quat(Quatd(axis: [0, 0, 1], angleDegrees: 90)))
            ])
            for offset: Int64 in 0...4 {
                XCTAssertEqual(try s.turn(atTick: start + offset), 22.5 * Double(offset), accuracy: 1e-9)
            }
        }
    }

    // MARK: ANIM-08

    func testExtrapolationOutsideTheKeys() throws {
        var s = try scene({ .objectTranslation($0) }, [
            Keyframe(tick: second, value: x(2)), Keyframe(tick: 2 * second, value: x(5)), Keyframe(tick: 3 * second, value: x(6))])
        func check(_ mode: TrackExtrapolation, _ expected: [(Double, Double)]) throws {
            s.clip.tracks[0].extrapolation = mode
            for (time, value) in expected { XCTAssertEqual(try s.position(time).x, value, accuracy: 1e-6, "\(mode) at \(time)") }
        }
        try check(.constant, [(0, 2), (4, 6)])
        try check(.continueSlope, [(0, -1), (0.5, 0.5), (2, 5), (4, 7), (5, 8)])
        try check(.cycle, [(4, 5), (5.5, 3.5), (0, 5)])
        try check(.pingPong, [(4, 5), (0, 5)])
        // Each run starts four higher than the one before, and four lower before the keys.
        try check(.cycleOffset, [(2, 5), (4, 9), (4.5, 9.5), (6, 13), (0, 1), (-1, -2)])
        s.clip.tracks[0].extrapolation = .continueSlope
        let raised = try s.position(4).x
        s.clip.action = ActionSettings(channels: [.init(trackID: s.clip.tracks[0].id, modifiers: [.affine(scale: 2, offset: 0)])])
        XCTAssertEqual(try s.position(4).x, raised * 2, accuracy: 1e-6, "Modifiers work on the continued curve.")
    }

    func testWeightedScaleCommandPreservesPlaybackBetweenSelectedKeys() throws {
        // Exact tick landings isolate tangent changes from rounding.
        let step: Int64 = 6_400_000, pivot = 5 * step
        let keys = [0, 2, 3, 4, 5, 6, 7, 8, 9, 12].map { n in
            Keyframe(tick: Int64(n) * step, value: x(Double(n % 3)), interpolation: .cubicHermite,
                     inTangent: [-1.25, 0, 0], outTangent: [3.5, 0, 0])
        }
        var source = try scene(TrackTarget.objectTranslation, keys)
        let track = source.clip.tracks[0].id
        let handles = keys.map { ActionHandle(keyID: $0.id, incoming: 0.2, outgoing: 0.55) }
        source.clip.action = ActionSettings(channels: [.init(trackID: track, handles: handles)])
        source.doc.clips[source.clip.id] = source.clip
        let selected = Set(keys[1...8].map(\.id))
        let refs = Set(selected.map { KeyRef(curve: .track(track), key: $0) })
        for factor in [0.5, 1.5] {
            let result = try DocumentReducer.apply(command: .scaleKeyframes(clipID: source.clip.id, keyIDs: selected,
                pivotTick: pivot, factor: factor), to: source.doc, selection: .init()).get()
            var scaled = source
            scaled.clip = try XCTUnwrap(result.snapshot.clips[source.clip.id])
            let editor = try source.doc.applying(.scaleTime(refs, pivot: pivot, factor: factor), clipID: source.clip.id)
            XCTAssertEqual(scaled.clip.action, source.clip.action)
            var worst = 0.0
            for sample in 0...(7 * 32) {
                let tick = 2 * step + Int64(sample) * (step / 32)
                let moved = pivot + Int64(Double(tick - pivot) * factor)
                let before = try XCTUnwrap(source.pose(atTick: tick).objectTransforms[source.box]).translation
                let after = try XCTUnwrap(scaled.pose(atTick: moved).objectTransforms[source.box]).translation
                worst = max(worst, simd_distance(before, after))
            }
            XCTAssertLessThan(worst, 1e-12, "Time scale \(factor)")
            XCTAssertEqual(scaled.clip.tracks[0].keyframes, editor.clips[source.clip.id]?.tracks[0].keyframes)
        }
    }

    func testContinueSlopeUsesHandlesStepsAndSingleKeys() throws {
        var s = try scene({ .objectTranslation($0) }, [
            Keyframe(tick: 0, value: x(0), interpolation: .cubicHermite, outTangent: [2, 0, 0]),
            Keyframe(tick: second, value: x(1), interpolation: .cubicHermite, inTangent: [-3, 0, 0])])
        s.clip.tracks[0].extrapolation = .continueSlope
        XCTAssertEqual(try s.position(-1).x, -2, accuracy: 1e-9)
        XCTAssertEqual(try s.position(2).x, -2, accuracy: 1e-9)
        s.clip.tracks[0].keyframes = keys([x(3), x(7)], .step)
        XCTAssertEqual(try s.position(5).x, 7)
        s.clip.tracks[0].keyframes = keys([x(3)])
        XCTAssertEqual(try s.position(5).x, 3)
        s.clip.tracks[0].extrapolation = .cycleOffset
        XCTAssertEqual(try s.position(5).x, 3)
    }

    func testRotationCyclesAndRefusesTheNewModes() throws {
        var s = try scene({ .objectRotation($0) }, keys([.quat(.identity), .quat(Quatd(axis: [0, 0, 1], angleDegrees: 80))]))
        s.clip.tracks[0].extrapolation = .cycle
        XCTAssertEqual(try s.turn(1.5), 40, accuracy: 1e-6)
        s.clip.tracks[0].extrapolation = .pingPong
        XCTAssertEqual(try s.turn(1.25), 60, accuracy: 1e-6)
        for mode in [TrackExtrapolation.continueSlope, .cycleOffset] {
            s.clip.tracks[0].extrapolation = mode
            s.doc.clips[s.clip.id] = s.clip
            XCTAssertFalse(AnimationEvaluator.validateClip(s.clip).filter { $0.severity == .error }.isEmpty)
        }
    }

    func testNoiseRepeatsForASeedAndDiffersPerAxis() throws {
        var s = try scene({ .objectTranslation($0) }, keys([.vec3(.zero)]))
        func use(_ seed: Int64) {
            s.clip.action = ActionSettings(channels: [.init(trackID: s.clip.tracks[0].id, modifiers: [.noise(amplitude: 2, hertz: 3, seed: seed)])])
        }
        use(4)
        let first = try (0..<200).map { try s.position(Double($0) / 24) }
        XCTAssertEqual(first, try (0..<200).map { try s.position(Double($0) / 24) })
        XCTAssertTrue(first.allSatisfy { simd_reduce_max(simd_abs($0)) <= 2 })
        XCTAssertGreaterThan(first.map(\.x).max()! - first.map(\.x).min()!, 1)
        XCTAssertNotEqual(first.map(\.x), first.map(\.y))
        for seed in [Int64.min, .max, 5] {
            use(seed)
            XCTAssertNotEqual(first, try (0..<200).map { try s.position(Double($0) / 24) })
        }
        // Smooth: a thousandth of a second moves it little.
        XCTAssertLessThan(abs(try s.position(1.0005).x - s.position(1).x), 0.05)
    }

    func testSteppedTimeHoldsWhatIsAboveIt() throws {
        var s = try scene({ .objectTranslation($0) }, keys([x(0), x(8)]))
        let id = s.clip.tracks[0].id, quarter = second / 4
        s.clip.action = ActionSettings(channels: [.init(trackID: id, modifiers: [.stepped(ticks: quarter)])])
        XCTAssertEqual(try [0, 0.2, 0.25, 0.49, 0.5, 1].map { try s.position($0).x }, [0, 0, 2, 2, 4, 8])
        let wave = ActionModifier.wave(amplitude: 1, hertz: 1)
        s.clip.action = ActionSettings(channels: [.init(trackID: id, modifiers: [wave, .stepped(ticks: quarter)])])
        XCTAssertEqual(try s.position(0.3).x, 2 + 1, accuracy: 1e-9)
        s.clip.action = ActionSettings(channels: [.init(trackID: id, modifiers: [.stepped(ticks: quarter), wave])])
        XCTAssertEqual(try s.position(0.3).x, 2 + sin(2 * .pi * 0.3), accuracy: 1e-6)
        var turned = try scene({ .objectRotation($0) }, keys([.quat(.identity), .quat(Quatd(axis: [0, 0, 1], angleDegrees: 80))]))
        turned.clip.action = ActionSettings(channels: [.init(trackID: turned.clip.tracks[0].id, modifiers: [.stepped(ticks: quarter)])])
        XCTAssertEqual(try turned.turn(0.4), 20, accuracy: 1e-6)
    }

    func testPropertyCurvesUseTheSameRulesAndStayInRange() throws {
        var s = try scene({ .objectTranslation($0) }, keys([x(0)]))
        let material = MaterialResource()
        s.doc.materials[material.id] = material
        let path = AnimatedPath(material.id.rawValue, .roughness)
        var curve = PropertyCurve(clipID: s.clip.id, target: path, keys: keys([.scalar(0.2), .scalar(0.9)]))
        func value(_ time: Double) throws -> Double {
            s.doc.propertyAnimation = PropertyAnimation(curves: [curve])
            return try XCTUnwrap(s.pose(time).propertyValues[path])
        }
        curve.channel = .init(trackID: curve.id, eases: [.init(keyID: curve.keys[0].id, curve: .init(.back, .easeOut))])
        XCTAssertEqual(try value(0.2), 0.2 + 0.7 * KeyEaseCurve(.back, .easeOut).value(at: 0.2), accuracy: 1e-6)
        XCTAssertLessThanOrEqual(try value(0.6), 1)
        curve.channel = nil
        curve.extrapolation = .continueSlope
        XCTAssertEqual(try value(1.1), 0.97, accuracy: 1e-6)
        XCTAssertEqual(try value(4), 1)
        XCTAssertEqual(try value(-4), 0)
    }

    // MARK: Bake

    func testBakeHoldsTheEvaluatedMotionAndMarkers() throws {
        var s = try scene({ .objectTranslation($0) }, keys([x(0), x(4)]))
        let camera = try XCTUnwrap(s.doc.objects.values.first { $0.kind.cameraData != nil }).id
        let track = s.clip.tracks[0]
        s.clip.endFrame = 72
        s.clip.tracks[0].extrapolation = .cycleOffset
        s.clip.action = ActionSettings(channels: [.init(trackID: track.id, modifiers: [.noise(amplitude: 0.3, hertz: 2, seed: 9)],
                                                        eases: [.init(keyID: track.keyframes[0].id, curve: .init(.bounce, .easeOut))])],
                                       markers: [.init(name: "Close", tick: second, camera: camera)])
        s.doc.clips[s.clip.id] = s.clip
        XCTAssertTrue(s.clip.requiresActionBake)
        let baked = try AnimationEvaluator.bakedAction(snapshot: s.doc, clipID: s.clip.id)
        XCTAssertEqual(baked.action?.markers, s.clip.action?.markers)
        XCTAssertTrue(baked.usesAnimationKeysOnly)
        let copy = Scene(doc: s.doc, clip: baked, box: s.box)
        for frame in 0...72 {
            let time = Double(frame) / 24
            XCTAssertEqual(simd_distance(try copy.position(time), try s.position(time)), 0, accuracy: 1e-9)
        }
    }

    func testOnlyRepetitionInsideTheRangeNeedsABake() throws {
        var clip = AnimationClip(name: "Loop", endFrame: 23, terminalKeyFrame: 24,
                                 tracks: [.init(target: .objectTranslation(ObjectID()), keyframes: keys([x(0), x(1)]), extrapolation: .cycle)])
        XCTAssertFalse(clip.requiresActionBake)
        clip.terminalKeyFrame = nil
        clip.endFrame = 48
        XCTAssertTrue(clip.requiresActionBake)
        clip.tracks[0].extrapolation = .constant
        XCTAssertFalse(clip.requiresActionBake)
    }
}

private extension AnimationClip {
    var usesAnimationKeysOnly: Bool { action?.channels.isEmpty != false && action?.layers.isEmpty != false }
}
