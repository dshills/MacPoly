import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

/// Every scene is compared through `SceneEvaluator`, which is what the canvas and the renderer use, and not through the maker's own check.
final class MotionKeysTests: XCTestCase {
    private struct Stage {
        var doc = DocumentSnapshot.makeEmpty()
        var clip = AnimationClip(name: "Drive", endFrame: 47)

        init() { doc.clips[clip.id] = clip; doc.renderSettings.activeClipID = clip.id }

        mutating func add(_ name: String, _ place: Transform = .identity, parent: ObjectID? = nil, rules: [ObjectConstraint] = []) -> ObjectID {
            let mesh = MeshID()
            doc.meshes[mesh] = .cube(size: .one)
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, parentID: parent, transform: place,
                                     kind: .mesh(MeshObjectData(meshID: mesh)), constraints: rules)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }

        mutating func key(_ target: TrackTarget, _ values: [(Int, KeyframeValue)], mode: InterpolationMode = .linear) {
            let clip = clip, keys = values.map { Keyframe(tick: clip.tick(atFrame: $0.0), value: $0.1, interpolation: mode) }
            doc.clips[clip.id]?.tracks.append(AnimationTrack(target: target, keyframes: keys))
        }

        /// A truck that drives a bend, turns and changes size, and a crate that follows it with an offset.
        static func truck() -> (stage: Stage, truck: ObjectID, crate: ObjectID) {
            var s = Stage()
            let truck = s.add("Truck")
            s.key(.objectTranslation(truck), [(0, .vec3([0, 0, 0])), (20, .vec3([4, 0, 1])), (47, .vec3([5, 2, 6]))], mode: .cubicHermite)
            s.key(.objectRotation(truck), [(0, .quat(.identity)), (24, .quat(.fromEulerXYZDegrees([0, 120, 0]))), (47, .quat(.fromEulerXYZDegrees([20, 230, 0])))])
            s.key(.objectScale(truck), [(0, .vec3(.one)), (47, .vec3([2, 2, 2]))])
            let crate = s.add("Crate", Transform(translation: [0, 1, -2], rotation: .fromEulerXYZDegrees([0, 30, 0])), rules: [.init(kind: .childOf(targetObjectID: truck))])
            return (s, truck, crate)
        }
    }

    private func apply(_ command: DocumentCommand, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState(), nextRevision: doc.revision + 1).get().snapshot
    }

    /// The largest distance of any object's corner or any bone's end, over all frames.
    private func distance(_ a: DocumentSnapshot, _ clipA: ClipID, _ b: DocumentSnapshot, _ clipB: ClipID, frames: ClosedRange<Int>, line: UInt = #line) throws -> Double {
        var far = 0.0
        for frame in frames {
            let x = SceneEvaluator().evaluate(snapshot: a, clipID: clipA, frame: frame), y = SceneEvaluator().evaluate(snapshot: b, clipID: clipB, frame: frame)
            XCTAssertFalse(x.hasBlockingErrors || y.hasBlockingErrors, "\(x.diagnostics) \(y.diagnostics)", line: line)
            for id in a.objects.keys {
                let from = try XCTUnwrap(x.worldMatrices[id], line: line), to = try XCTUnwrap(y.worldMatrices[id], line: line)
                for i in 0..<8 {
                    let p = SIMD3<Double>(i & 1 == 0 ? -0.5 : 0.5, i & 2 == 0 ? -0.5 : 0.5, i & 4 == 0 ? -0.5 : 0.5)
                    far = max(far, simd_distance(from.transformPoint(p), to.transformPoint(p)))
                }
            }
            for rig in x.skeletons {
                let other = try XCTUnwrap(y.skeletons.first { $0.id == rig.id }, line: line)
                XCTAssertEqual(rig.bones.count, other.bones.count, line: line)
                for (one, two) in zip(rig.bones, other.bones) { far = max(far, simd_distance(one.headWorld, two.headWorld), simd_distance(one.tailWorld, two.tailWorld)) }
            }
        }
        return far
    }

    /// Once with every key and once with as few as possible, each compared on every frame, and each undone.
    /// `thins` off is for motion that may need any number of keys, such as a foot on bumpy ground.
    /// `everyKeyCounts` is for motion that bends on every frame: then nothing is thinned out, the result says so, and leaving out any one key really shows.
    @discardableResult
    private func proves(_ doc: DocumentSnapshot, _ objects: [ObjectID], clip: ClipID, frames: ClosedRange<Int> = 0...47, everyKeyCounts: Bool = false, thins: Bool = true, line: UInt = #line) throws -> (after: DocumentSnapshot, result: MotionKeys.Result) {
        let sources = Set(MotionKeys.sources(of: objects, in: doc).map(\.source))
        XCTAssertFalse(sources.isEmpty, line: line)
        let every = try MotionKeys.make(sources, in: doc, options: .init(clipID: clip, tolerance: nil))
        XCTAssertLessThan(try distance(doc, clip, try apply(every.command, doc), clip, frames: frames, line: line), 1.1e-5, "Every frame", line: line)
        let few = try MotionKeys.make(sources, in: doc, options: .init(clipID: clip)), after = try apply(few.command, doc)
        XCTAssertLessThan(try distance(doc, clip, after, clip, frames: frames, line: line), 0.00101, "At most 1 mm", line: line)
        if everyKeyCounts {
            XCTAssertEqual(few.keys, every.keys, line: line)
            XCTAssertTrue(few.notes.contains { $0.hasPrefix("Nothing could be thinned out") }, "\(few.notes)", line: line)
            let made = try XCTUnwrap(after.clips[clip], line: line), old = Set(doc.clips[clip]?.tracks.map(\.target) ?? [])
            for (t, track) in made.tracks.enumerated() where !old.contains(track.target) {
                for k in track.keyframes.indices.dropFirst().dropLast() {
                    var without = after
                    without.clips[clip]?.tracks[t].keyframes.remove(at: k)
                    let frame = frames.lowerBound + k
                    XCTAssertGreaterThan(try distance(doc, clip, without, clip, frames: frame...frame, line: line), 0.001, "Key \(k) of track \(t) is not needed.", line: line)
                }
            }
        } else if !thins {
            XCTAssertLessThanOrEqual(few.keys, every.keys, line: line)
        } else {
            XCTAssertLessThan(few.keys, every.keys, line: line)
            XCTAssertFalse(few.notes.contains { $0.hasPrefix("Nothing could be thinned out") }, line: line)
        }
        XCTAssertTrue(MotionKeys.sources(of: objects, in: after).isEmpty, "Nothing else moves them now.", line: line)
        let history = TransactionHistory(initialSnapshot: doc)
        XCTAssertTrue(history.commit(command: few.command).isCommitted, line: line)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), doc.semanticHash(), "One undo brings everything back.", line: line)
        return (after, few)
    }

    // MARK: Objects

    func testAFollowingObjectKeepsItsWayByKeysAlone() throws {
        let (s, _, crate) = Stage.truck()
        let (after, result) = try proves(s.doc, [crate], clip: s.clip.id)
        XCTAssertEqual(after.objects[crate]?.constraints.map(\.enabled), [false], "Switched off, not gone.")
        XCTAssertEqual(result.clips.map(\.clipID), [s.clip.id])
        XCTAssertLessThanOrEqual(try XCTUnwrap(result.worst).error, 0.001)
        let gone = try apply(try MotionKeys.make([.rules(crate)], in: s.doc, options: .init(clipID: s.clip.id, afterwards: .remove)).command, s.doc)
        XCTAssertEqual(gone.objects[crate]?.constraints, [])
        XCTAssertLessThan(try distance(s.doc, s.clip.id, gone, s.clip.id, frames: 0...47), 0.00101)
    }

    /// The order of the parents decides nothing: both get keys, and the errors must not add up beyond the limit.
    func testAParentAndItsChildWithRulesOfTheirOwn() throws {
        var (s, truck, crate) = Stage.truck()
        let lamp = s.add("Lamp", Transform(translation: [3, 0, 0]), parent: crate, rules: [.init(kind: .trackTo(targetObjectID: truck, trackAxis: .negZ, upAxis: .y))])
        let post = s.add("Post", Transform(translation: [0, 6, 0]), parent: lamp)
        let (after, _) = try proves(s.doc, [lamp, crate], clip: s.clip.id)
        XCTAssertFalse(after.hasTransformAnimationTracks(for: post), "It rides along and needs no keys.")
    }

    /// Only what the sources changed gets new keys.
    func testOwnKeysOfOtherValuesStayAsTheyAre() throws {
        var s = Stage()
        let goal = s.add("Goal"), eye = s.add("Eye", Transform(translation: [0, 0, 5]), rules: [])
        s.key(.objectTranslation(goal), [(0, .vec3([-3, 0, 0])), (47, .vec3([3, 2, 0]))])
        s.key(.objectTranslation(eye), [(0, .vec3([0, 0, 5])), (30, .vec3([0, 1, 5]))], mode: .cubicHermite)
        s.doc.objects[eye]?.constraints = [.init(kind: .trackTo(targetObjectID: goal, trackAxis: .negZ, upAxis: .y))]
        let (after, _) = try proves(s.doc, [eye], clip: s.clip.id)
        func track(_ doc: DocumentSnapshot) -> AnimationTrack? { doc.clips[s.clip.id]?.tracks.first { $0.target == .objectTranslation(eye) } }
        XCTAssertEqual(track(after), track(s.doc))
        XCTAssertNil(after.clips[s.clip.id]?.tracks.first { $0.target == .objectScale(eye) })
    }

    func testMoreThanHalfATurnKeepsItsWay() throws {
        var s = Stage()
        let hub = s.add("Hub"), blade = s.add("Blade", Transform(translation: [2, 0, 0]))
        // One and a half turns, with keys that never leave more than a third of a turn between them.
        s.key(.objectRotation(hub), (0...6).map { ($0 * 47 / 6, .quat(.fromEulerXYZDegrees([0, Double($0) * 90, 0]))) })
        s.doc.objects[blade]?.constraints = [.init(kind: .childOf(targetObjectID: hub))]
        let (after, _) = try proves(s.doc, [blade], clip: s.clip.id)
        let keys = try XCTUnwrap(after.clips[s.clip.id]?.tracks.first { $0.target == .objectRotation(blade) }?.keyframes)
        for (a, b) in zip(keys, keys.dropFirst()) {
            guard case .quat(let p) = a.value, case .quat(let q) = b.value else { return XCTFail("Turns") }
            XCTAssertLessThan(p.angularDistanceDegrees(to: q), 179)
        }
    }

    func testDriversBecomeKeysAndGo() throws {
        var s = Stage()
        let cart = s.add("Cart"), wheel = s.add("Wheel", Transform(translation: [0, 0.5, 0]))
        s.key(.objectTranslation(cart), [(0, .vec3(.zero)), (47, .vec3([6, 0, 0]))], mode: .cubicHermite)
        s.doc.propertyAnimation = .init(drivers: [
            .init(target: .init(wheel.rawValue, .locationX), expression: "x * 0.5 + sin(time * 3)", variables: ["x": .init(cart.rawValue, .locationX)]),
            .init(target: .init(wheel.rawValue, .scaleY), expression: "1 + time")
        ])
        let (after, result) = try proves(s.doc, [wheel], clip: s.clip.id)
        XCTAssertNil(after.propertyAnimation)
        XCTAssertEqual(result.driversRemoved, 2)
        XCTAssertTrue(result.notes.contains { $0.contains("2 drivers go") && $0.contains("Undo") }, "\(result.notes)")
    }

    /// A driver that reads the crate sees its value before the rule. Afterwards it would see the keys.
    func testSomethingThatWouldChangeIsNamedAndNothingHappens() throws {
        var (s, _, crate) = Stage.truck()
        let needle = s.add("Needle")
        s.doc.propertyAnimation = .init(drivers: [.init(target: .init(needle.rawValue, .locationY), expression: "x", variables: ["x": .init(crate.rawValue, .locationX)])])
        XCTAssertThrowsError(try MotionKeys.make([.rules(crate)], in: s.doc, options: .init(clipID: s.clip.id))) { error in
            let refusal = error as? MotionKeys.Refusal
            XCTAssertTrue(refusal?.message.contains("Needle") == true, "\(error)")
            XCTAssertEqual(refusal?.alsoNeeds, needle)
        }
        try proves(s.doc, [crate, needle], clip: s.clip.id)
    }

    /// Letting go on cue is a cut. It must not become a slide from one frame to the next.
    func testAJumpStaysAJumpBetweenTheFrames() throws {
        var (s, _, crate) = Stage.truck()
        let rule = try XCTUnwrap(s.doc.objects[crate]?.constraints.first)
        s.doc.propertyAnimation = .init(curves: [.init(clipID: s.clip.id, target: .init(crate.rawValue, .constraintInfluence, element: rule.id),
            keys: [Keyframe(tick: 0, value: .scalar(1), interpolation: .step), Keyframe(tick: s.clip.tick(atFrame: 24), value: .scalar(0), interpolation: .step)])])
        let (after, _) = try proves(s.doc, [crate], clip: s.clip.id)
        let tick = s.clip.tick(atFrame: 24) - 1
        func place(_ doc: DocumentSnapshot) throws -> SIMD3<Double> {
            let c = try XCTUnwrap(SceneEvaluator().evaluate(snapshot: doc, clipID: s.clip.id, tick: tick).worldMatrices[crate]).columns.3
            return [c.x, c.y, c.z]
        }
        // The truck drives about 25 cm in one frame. The jump is much longer.
        XCTAssertLessThan(simd_distance(try place(s.doc), try place(after)), 0.4)
    }

    func testStripsGetALayerOnTop() throws {
        var (s, _, crate) = Stage.truck()
        let show = AnimationClip(name: "Show", endFrame: 47, action: ActionSettings(layers: [ActionLayer(name: "Base", solo: true, strips: [ActionStrip(clip: s.doc.clips[s.clip.id]!)])]))
        s.doc.clips[show.id] = show
        let (after, _) = try proves(s.doc, [crate], clip: show.id)
        XCTAssertLessThan(try distance(s.doc, s.clip.id, after, s.clip.id, frames: 0...47), 0.00101, "The animation inside the strip looks the same, too.")
        // A strip that is open for editing hides the others.
        s.doc.clips[show.id]?.action?.tweakStripID = show.action?.layers[0].strips[0].id
        XCTAssertThrowsError(try MotionKeys.make([.rules(crate)], in: s.doc, options: .init(clipID: show.id))) { XCTAssertTrue($0.localizedDescription.contains("Close it first")) }
    }

    func testOtherAnimationsKeepTheirLookOrAreNamed() throws {
        var (s, truck, crate) = Stage.truck()
        var back = AnimationClip(name: "Reverse", endFrame: 20)
        back.tracks = [AnimationTrack(target: .objectTranslation(truck), keyframes: [Keyframe(tick: 0, value: .vec3([9, 0, 0])), Keyframe(tick: back.tick(atFrame: 20), value: .vec3([2, 3, 0]))])]
        s.doc.clips[back.id] = back
        let (after, result) = try proves(s.doc, [crate], clip: s.clip.id)
        XCTAssertEqual(Set(result.clips.map(\.name)), ["Drive", "Reverse"])
        XCTAssertLessThan(try distance(s.doc, back.id, after, back.id, frames: 0...20), 0.00101)
        let alone = try MotionKeys.make([.rules(crate)], in: s.doc, options: .init(clipID: s.clip.id, otherClips: false))
        XCTAssertEqual(alone.clips.map(\.name), ["Drive"])
        XCTAssertTrue(alone.notes.contains { $0.contains("‘Reverse’") }, "\(alone.notes)")
    }

    func testAPartOfTheAnimation() throws {
        let (s, _, crate) = Stage.truck()
        let after = try apply(try MotionKeys.make([.rules(crate)], in: s.doc, options: .init(clipID: s.clip.id, frames: 10...20)).command, s.doc)
        XCTAssertLessThan(try distance(s.doc, s.clip.id, after, s.clip.id, frames: 10...20), 0.00101)
        XCTAssertThrowsError(try MotionKeys.make([.rules(crate)], in: s.doc, options: .init(clipID: s.clip.id, frames: 10...200)))
    }

    func testRefusalsLeaveNothingBehind() throws {
        var (s, _, crate) = Stage.truck()
        XCTAssertThrowsError(try MotionKeys.make([], in: s.doc))
        XCTAssertThrowsError(try MotionKeys.make([.rules(crate)], in: s.doc, options: .init(tolerance: .nan)))
        XCTAssertThrowsError(try MotionKeys.make([.rules(ObjectID())], in: s.doc))
        s.doc.objects[crate]?.locked = true
        XCTAssertThrowsError(try MotionKeys.make([.rules(crate)], in: s.doc)) { XCTAssertTrue($0.localizedDescription.contains("‘Crate’ is locked")) }
    }

    func testCancellingStopsTheWork() async throws {
        let (s, _, crate) = Stage.truck()
        let doc = s.doc
        let work = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try MotionKeys.make([.rules(crate)], in: doc)
        }
        do { _ = try await work.value; XCTFail("It should stop.") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
    }

    // MARK: Rules between objects

    private static func rule(_ rule: ObjectRule, _ influence: Double = 1, bone: BoneLink? = nil) -> ObjectConstraint { ObjectConstraint(influence: influence, kind: .rule(rule), targetBone: bone) }

    /// Hills up to 1.6 m high, made of flat faces, so that the foot bends its way at every edge.
    private static func hills() throws -> MeshHandle {
        let flat = MeshHandle.plane(width: 20, depth: 20, segX: 80, segZ: 80)
        return try XCTUnwrap(flat.deformed(to: flat.vertices.map { SIMD3($0.position.x, 0.8 + 0.5 * sin($0.position.x * 0.9) + 0.3 * cos($0.position.z * 1.3), $0.position.z) }))
    }

    func testAFootOnUnevenGround() throws {
        for (way, leans) in [(SurfaceRule.Way.ride, true), (.rest, false), (.neverThrough, true)] {
            var s = Stage()
            let ground = s.add("Hills"), mesh = try XCTUnwrap(s.doc.objects[ground]?.kind.meshData?.meshID)
            s.doc.meshes[mesh] = try Self.hills()
            let foot = s.add("Foot", Transform(scale: [0.3, 0.1, 0.6]), rules: [Self.rule(.surface(.init(way: way, gap: 0.05, leans: leans), on: ground))])
            s.key(.objectTranslation(foot), [(0, .vec3([-6, 0, -2])), (24, .vec3([0, 1.4, 0])), (47, .vec3([6, 0, 3]))])
            let height = try XCTUnwrap(SceneEvaluator().evaluate(snapshot: s.doc, clipID: s.clip.id, frame: 10).worldMatrices[foot]).columns.3.y
            XCTAssertGreaterThan(height, 0.05, "It stands on the hills and not on its own keys.")
            try proves(s.doc, [foot], clip: s.clip.id, thins: false)
        }
    }

    /// The ankle reaches for a goal that stays on a slope. Only the goal gets keys, and the leg looks the same.
    func testTheGoalOfALegOnASlope() throws {
        var h = HeroScene(), s = Stage()
        let block = SceneObject(name: "Step", collectionID: h.doc.rootCollectionID, transform: Transform(translation: [1.2, 0.35, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 12), scale: [3, 0.4, 3]),
                                kind: try XCTUnwrap(h.doc.objects[h.sword]?.kind))
        let goal = SceneObject(name: "Foot Goal", collectionID: h.doc.rootCollectionID, kind: .empty, constraints: [Self.rule(.surface(.init(gap: 0.1), on: block.id))])
        for object in [block, goal] { h.doc.objects[object.id] = object; h.doc.objectOrder.append(object.id); h.doc.collections[h.doc.rootCollectionID]?.objectIDs.append(object.id) }
        let rig = h.rig.id, ankle = h.hand
        h.doc.skeletons[rig]?.ikConstraints = [IKConstraint(name: "Leg", endEffectorJointID: ankle, chainLength: 2, targetObjectID: goal.id)]
        h.doc.clips[s.clip.id] = s.clip
        h.doc.renderSettings.activeClipID = s.clip.id
        s.doc = h.doc
        s.key(.objectTranslation(goal.id), [(0, .vec3([0.6, 0, 0])), (47, .vec3([1.2, 0, 0.5]))], mode: .cubicHermite)
        try proves(s.doc, [goal.id], clip: s.clip.id)
        try proves(s.doc, [goal.id, h.hero], clip: s.clip.id, thins: false)
    }

    /// The foot tilts with the hills that its goal rides over. First only the goal turns into keys, then the leg as well.
    func testAFootThatTiltsWithTheGround() throws {
        var walker = FootTiltTests.Walker(ground: try Self.hills(), at: Transform(scale: [1, 0.2, 1]))
        try walker.plant(way: .ride)
        XCTAssertNotNil(walker.joints.ikConstraints.first?.flatTurn)
        let start = try XCTUnwrap(walker.doc.objects[walker.goal]).transform.translation
        walker.move(.objectTranslation(walker.goal), [(0, .vec3(start + [0, 0, -0.3])), (24, .vec3(start + [0.1, 0.12, 0])), (48, .vec3(start + [0, 0, 0.4]))])
        let clip = try XCTUnwrap(walker.doc.renderSettings.activeClipID)
        let (after, _) = try proves(walker.doc, [walker.goal], clip: clip, frames: 0...48, thins: false)
        XCTAssertNotNil(after.skeletons[walker.rig]?.ikConstraints.first?.flatTurn, "The foot still tilts with its goal.")
        try proves(walker.doc, [walker.goal, walker.shoe], clip: clip, frames: 0...48, thins: false)
    }

    /// Only the wheel has keys. The piston slides in a cylinder that leans, on a rod of fixed length.
    func testAPistonOnItsWheel() throws {
        var s = Stage()
        let engine = s.add("Engine", Transform(translation: [3, 1, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 25))), wheel = s.add("Wheel", parent: engine)
        let pin = s.add("Pin", Transform(translation: [0.5, 0, 0], scale: [0.1, 0.1, 0.1]), parent: wheel)
        let piston = s.add("Piston", Transform(translation: [0, 2, 0]), parent: engine, rules: [Self.rule(.distance(.init(length: 2, slide: .y), to: pin))])
        s.key(.objectRotation(wheel), (0...4).map { ($0 * 47 / 4, .quat(Quatd(axis: [0, 0, 1], angleDegrees: Double($0) * 90))) })
        let (after, _) = try proves(s.doc, [piston], clip: s.clip.id, thins: false)
        XCTAssertEqual(after.clips[s.clip.id]?.tracks.filter { $0.target.objectID == piston }.map(\.target), [.objectTranslation(piston)], "It only slides, so it needs only positions.")
    }

    func testRopesMixesLimitsAndLinkedMoves() throws {
        let (base, truck, _) = Stage.truck()
        let link = LinkedMovement(source: .init(.move, .z, from: 0, to: 6), result: .init(.turn, .x, from: 0, to: 80), goesOn: true)
        for (name, rules) in [
            ("Rope", [Self.rule(.distance(.init(way: .rope, length: 2), to: truck))]), ("Bumper", [Self.rule(.distance(.init(way: .bumper, length: 3), to: truck), 0.6)]),
            ("Match", [Self.rule(.match(truck))]), ("Half match", [Self.rule(.match(truck), 0.5)]), ("Move", [Self.rule(.move(link, with: truck))]),
            ("Match in a box", [Self.rule(.match(truck)), Self.rule(.limitScale(smallest: nil, largest: SIMD3(repeating: 1.4))), .init(kind: .limitLocation(min: nil, max: [4, 1, 4]))])
        ] {
            var s = base
            let thing = s.add(name, Transform(translation: [1, 0, 2]), rules: rules)
            try proves(s.doc, [thing], clip: s.clip.id, thins: false)
        }
        var s = base
        let other = s.add("Other")
        s.key(.objectTranslation(other), [(0, .vec3([0, 4, 0])), (47, .vec3([2, 1, 3]))])
        let ball = s.add("Ball", Transform(translation: [0, 2, 0]), rules: [Self.rule(.mix([MixMember(truck, share: 1), MixMember(other, share: 2)]))])
        try proves(s.doc, [ball], clip: s.clip.id, thins: false)
    }

    /// Every constraint that can follow a bone, on a character whose arm waves.
    func testBonesAsTargets() throws {
        let hero = HeroScene(), hand = try hero.link(hero.hand), arm = try hero.link(hero.arm)
        let link = LinkedMovement(source: .init(.turn, .z, from: 0, to: 60), result: .init(.move, .y, from: 0, to: 1), goesOn: true)
        for (name, rule) in [
            ("Distance", Self.rule(.distance(.init(length: 1), to: nil), bone: hand)), ("Match", Self.rule(.match(nil), bone: hand)), ("Move", Self.rule(.move(link, with: nil), bone: arm)),
            ("Mix", Self.rule(.mix([MixMember(hand), MixMember(arm)]))), ("Aim", ObjectConstraint(kind: .trackTo(targetObjectID: nil, trackAxis: .negZ, upAxis: .y), targetBone: hand)),
            ("Position", ObjectConstraint(kind: .copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: [0, 0.5, 0]), targetBone: hand)),
            ("Rotation", ObjectConstraint(kind: .copyRotation(targetObjectID: nil, useX: true, useY: true, useZ: true), targetBone: hand)),
            ("Orbit", ObjectConstraint(kind: .orbitAround(targetObjectID: nil, radius: 1, speedDegreesPerSecond: 40, axis: .y, phaseDegrees: 0), targetBone: hand))
        ] {
            var s = Stage()
            s.doc = hero.doc
            s.doc.clips[s.clip.id] = s.clip
            s.doc.renderSettings.activeClipID = s.clip.id
            s.key(.jointRotation(hero.rig.id, hero.arm), [(0, .quat(.identity)), (20, .quat(Quatd(axis: [0, 0, 1], angleDegrees: 70))), (47, .quat(Quatd(axis: [1, 0, 1], angleDegrees: -30)))])
            let lamp = s.add(name, Transform(translation: [2, 1, 3]), rules: [rule])
            let first = SceneEvaluator().evaluate(snapshot: s.doc, clipID: s.clip.id, frame: 0).worldMatrices[lamp], later = SceneEvaluator().evaluate(snapshot: s.doc, clipID: s.clip.id, frame: 20).worldMatrices[lamp]
            XCTAssertNotEqual(first, later, "\(name) follows the bone.")
            try proves(s.doc, [lamp], clip: s.clip.id, thins: false)
        }
    }

    func testTheWordsSayWhatMovesItAndWaitingRulesAreLeftOut() throws {
        let hero = HeroScene(), hand = try hero.link(hero.hand)
        var (s, truck, crate) = Stage.truck()
        func words(_ rules: ObjectConstraint...) -> String? {
            s.doc.objects[crate]?.constraints = rules
            return MotionKeys.sources(of: [crate], in: s.doc).first?.title
        }
        XCTAssertEqual(MotionKeys.sources(of: [crate], in: s.doc).map(\.title), ["‘Crate’ is carried by ‘Truck’"])
        XCTAssertEqual(words(Self.rule(.distance(.init(length: 1), to: truck))), "‘Crate’ keeps its distance from ‘Truck’")
        XCTAssertEqual(words(Self.rule(.surface(.init(), on: truck))), "‘Crate’ stays on ‘Truck’")
        XCTAssertEqual(words(Self.rule(.surface(.init(), on: nil))), "‘Crate’ stays on a level floor")
        XCTAssertEqual(words(Self.rule(.match(truck)), Self.rule(.limitScale(smallest: nil, largest: .one))), "‘Crate’ matches ‘Truck’ and keeps its size within limits")
        XCTAssertEqual(words(.init(kind: .trackTo(targetObjectID: truck, trackAxis: .negZ, upAxis: .y))), "‘Crate’ aims at ‘Truck’")
        XCTAssertNil(words(Self.rule(.distance(.init(length: 1), to: nil))), "Nothing is chosen to keep a distance from.")
        for (id, object) in hero.doc.objects { s.doc.objects[id] = object }
        s.doc.skeletons = hero.doc.skeletons
        XCTAssertEqual(words(Self.rule(.match(nil), bone: hand)), "‘Crate’ matches ‘Hand.R’ of ‘Hero’")
        XCTAssertEqual(words(Self.rule(.mix([MixMember(hand), MixMember(truck)]))), "‘Crate’ follows ‘Hand.R’ of ‘Hero’ and ‘Truck’ together")
    }

    // MARK: Bones and physics

    func testABoneAttachmentAndTheArmThatReaches() throws {
        var s = HeroScene()
        let goal = SceneObject(name: "Goal", collectionID: s.doc.rootCollectionID, transform: Transform(translation: [1, 2, 0.5]), kind: .empty)
        s.doc.objects[goal.id] = goal
        s.doc.objectOrder.append(goal.id)
        s.doc.collections[s.doc.rootCollectionID]?.objectIDs.append(goal.id)
        try s.attach()
        let hand = s.hand, rig = s.rig.id
        s.doc.skeletons[rig]?.ikConstraints = [IKConstraint(name: "Reach", endEffectorJointID: hand, chainLength: 2, targetObjectID: goal.id)]
        let clip = AnimationClip(name: "Wave", endFrame: 47, tracks: [
            AnimationTrack(target: .objectTranslation(goal.id), keyframes: [Keyframe(tick: 0, value: .vec3([1, 2, 0.5])),
                Keyframe(tick: TimeClock.frameToTicks(frame: 20, fps: 24), value: .vec3([0.4, 2.8, 0.6])), Keyframe(tick: TimeClock.frameToTicks(frame: 47, fps: 24), value: .vec3([1.2, 1.4, -0.3]))])])
        s.doc.clips[clip.id] = clip
        // The bones alone: the sword stays attached and follows them.
        let (after, _) = try proves(s.doc, [s.hero], clip: clip.id, everyKeyCounts: true)
        XCTAssertEqual(after.skeletons[s.rig.id]?.ikConstraints.map(\.weight), [0])
        XCTAssertEqual(after.objects[s.sword]?.constraints, s.doc.objects[s.sword]?.constraints)
        // The sword alone, and both.
        try proves(s.doc, [s.sword], clip: clip.id)
        try proves(s.doc, [s.sword, s.hero], clip: clip.id)
    }

    /// The keys close the eyes exactly when they closed by themselves, once and not twice, and as a baked or exported animation has them.
    func testBlinkingBecomesKeysAndIsSwitchedOff() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let hero = ObjectID(), made = try doc.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [.idle]))
        doc = try apply(made.command, doc)
        if doc.objects[hero]?.kind.meshData?.blinking == nil { doc = try apply(doc.blinkingCommand(true, for: hero), doc) }
        let eyes = try XCTUnwrap(doc.objects[hero]?.kind.meshData?.blinking?.keys)
        let long = AnimationClip(name: "Long", endFrame: 287)
        doc.clips[long.id] = long
        let item = try XCTUnwrap(MotionKeys.sources(of: [hero], in: doc).first { $0.source == .blinking(hero) })
        XCTAssertFalse(item.isChosenAtFirst)
        func closed(_ scene: DocumentSnapshot, _ frame: Int) -> [Double] {
            let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: long.id, frame: frame)
            return eyes.map { pose.shapeKeyWeights[$0] ?? 0 }
        }
        func blinks(_ scene: DocumentSnapshot) -> Int {
            let shut = (0...287).map { closed(scene, $0)[0] > 0.5 }
            return zip(shut, shut.dropFirst()).count { !$0 && $1 }
        }
        XCTAssertGreaterThanOrEqual(blinks(doc), 2)
        let baked = try AnimationEvaluator.bakedAction(snapshot: doc, clipID: long.id)
        for tolerance in [nil, 0.001] as [Double?] {
            let result = try MotionKeys.make([item.source], in: doc, options: .init(clipID: long.id, tolerance: tolerance)), after = try apply(result.command, doc)
            XCTAssertNil(after.objects[hero]?.kind.meshData?.blinking)
            XCTAssertEqual(blinks(after), blinks(doc))
            for frame in 0...287 {
                for (i, pair) in zip(closed(doc, frame), closed(after, frame)).enumerated() {
                    XCTAssertEqual(pair.0, pair.1, accuracy: tolerance == nil ? 1e-6 : 0.0101, "frame \(frame)")
                    guard case .scalar(let old)? = baked.tracks.first(where: { $0.target == .shapeKeyWeight(hero, eyes[i]) })?.keyframes[frame].value else { return XCTFail("No baked blink") }
                    XCTAssertEqual(old, pair.0, accuracy: 1e-9)
                }
            }
        }
    }

    func testPhysicsBecomesAnOrdinaryAnimation() throws {
        var s = Stage()
        s.doc.clips = [:]
        s.doc.renderSettings.activeClipID = nil
        let box = s.add("Box", Transform(translation: [0, 3, 0], rotation: .fromEulerXYZDegrees([20, 10, 35]))), other = s.add("Ball", Transform(translation: [0.4, 5, 0]))
        s.doc.objects[box]?.physics = ObjectPhysics()
        s.doc.objects[other]?.physics = ObjectPhysics()
        s.doc.physics = ScenePhysics(world: .init(endFrame: 40))
        let bake = try PhysicsRun.bake(s.doc)
        let doc = try apply(.setPhysicsResult(bake), s.doc), sources = Set(MotionKeys.sources(of: [box], in: doc).map(\.source))
        XCTAssertEqual(sources, [.physics])
        for tolerance in [nil, 0.001] as [Double?] {
            let result = try MotionKeys.make(sources, in: doc, options: .init(tolerance: tolerance)), after = try apply(result.command, doc)
            let clip = try XCTUnwrap(after.renderSettings.activeClipID)
            XCTAssertNotEqual(clip, bake.clip.id)
            XCTAssertEqual(after.clips.count, 1)
            XCTAssertEqual(after.clips[clip]?.name, bake.clip.name)
            XCTAssertNil(after.physics?.result)
            XCTAssertNil(after.keyEditRefusal(clipID: clip), "These keys can be edited.")
            XCTAssertEqual(after.objects[box]?.physics?.isEnabled, false)
            XCTAssertLessThan(try distance(doc, bake.clip.id, after, clip, frames: 0...40), tolerance == nil ? 1.1e-5 : 0.00101)
        }
        var moved = doc
        moved.objects[box]?.transform.translation.y = 4
        XCTAssertThrowsError(try MotionKeys.make([.physics], in: moved)) { XCTAssertTrue($0.localizedDescription.contains("out of date")) }
    }

    /// A plate glides over the hills because of its rule, and a box lands on it. Both turn into keys together.
    func testPhysicsOnAPlateThatStandsOnTheGround() throws {
        var s = Stage()
        let ground = s.add("Hills"), mesh = try XCTUnwrap(s.doc.objects[ground]?.kind.meshData?.meshID)
        s.doc.meshes[mesh] = try Self.hills()
        let plate = s.add("Plate", Transform(scale: [2, 0.2, 2]), rules: [Self.rule(.surface(.init(gap: 0.05), on: ground))])
        s.key(.objectTranslation(plate), [(0, .vec3([0, 0, 0])), (47, .vec3([0.5, 0, 0]))])
        let box = s.add("Box", Transform(translation: [0, 3.5, 0], rotation: .fromEulerXYZDegrees([10, 0, 15])))
        s.doc.objects[plate]?.physics = ObjectPhysics(kind: .obstacle)
        s.doc.objects[box]?.physics = ObjectPhysics()
        s.doc.physics = ScenePhysics(world: .init(endFrame: 40))
        let bake = try PhysicsRun.bake(s.doc), doc = try apply(.setPhysicsResult(bake), s.doc)
        let last = SceneEvaluator().evaluate(snapshot: doc, clipID: bake.clip.id, frame: 40).worldMatrices
        XCTAssertGreaterThan(try XCTUnwrap(last[plate]).columns.3.y, 0.5, "The plate is up on the hills.")
        XCTAssertGreaterThan(try XCTUnwrap(last[box]).columns.3.y, try XCTUnwrap(last[plate]).columns.3.y + 0.3, "The box lies on the plate.")
        let sources = Set(MotionKeys.sources(of: [plate, box], in: doc).map(\.source))
        XCTAssertEqual(sources, [.rules(plate), .physics])
        for tolerance in [nil, 0.001] as [Double?] {
            let limit = tolerance == nil ? 1.1e-5 : 0.00101
            let after = try apply(try MotionKeys.make(sources, in: doc, options: .init(tolerance: tolerance)).command, doc), clip = try XCTUnwrap(after.renderSettings.activeClipID)
            XCTAssertNil(after.physics?.result)
            XCTAssertLessThan(try distance(doc, bake.clip.id, after, clip, frames: 0...40), limit)
            XCTAssertLessThan(try distance(s.doc, s.clip.id, after, s.clip.id, frames: 0...47), limit, "The animation that physics started from looks the same, too.")
        }
    }

    // MARK: The command

    func testKeysForUnknownOrLockedThingsAreRefused() throws {
        var (s, truck, crate) = Stage.truck()
        func refuses(_ tracks: [AnimationTrack], _ note: String, line: UInt = #line) {
            XCTAssertThrowsError(try apply(.setMotionKeys(clipID: s.clip.id, tracks: tracks), s.doc), note, line: line)
        }
        let key = Keyframe(tick: 0, value: .vec3(.one))
        refuses([], "nothing")
        refuses([.init(target: .objectTranslation(ObjectID()), keyframes: [key])], "unknown object")
        refuses([.init(target: .jointTranslation(SkeletonID(), JointID()), keyframes: [key])], "unknown bone")
        refuses([.init(target: .shapeKeyWeight(crate, ShapeKeyID()), keyframes: [Keyframe(tick: 0, value: .scalar(1))])], "unknown shape")
        refuses([.init(target: .objectTranslation(crate), keyframes: [])], "no keys")
        refuses([.init(target: .objectTranslation(crate), keyframes: [key, Keyframe(tick: 0, value: .vec3(.zero))])], "two keys at once")
        refuses([.init(target: .objectTranslation(crate), keyframes: [Keyframe(tick: 0, value: .scalar(1))])], "wrong kind")
        refuses([.init(target: .objectTranslation(crate), keyframes: [Keyframe(tick: 0, value: .vec3([.nan, 0, 0]))])], "not a number")
        refuses([.init(target: .objectScale(crate), keyframes: [key, Keyframe(tick: 9, value: .vec3([-1, 1, 1]))])], "through zero")
        let good = AnimationTrack(target: .objectTranslation(truck), keyframes: [key]), after = try apply(.setMotionKeys(clipID: s.clip.id, tracks: [good]), s.doc)
        XCTAssertEqual(after.clips[s.clip.id]?.tracks.filter { $0.target == good.target }.map(\.keyframes), [[key]])
        XCTAssertEqual(after.clips[s.clip.id]?.tracks.count, 3, "The other tracks stay.")
        s.doc.objects[truck]?.locked = true
        refuses([good], "locked")
    }

    /// The time for a long scene, and proof that nobody waits in the dark.
    func testAThousandFramesWithACharacter() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let hero = ObjectID(), made = try doc.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, moves: .init(moves: [.walk]))
        doc = try apply(made.command, doc)
        var walk = try XCTUnwrap(doc.clips.values.first)
        walk.endFrame = 999
        walk.terminalKeyFrame = nil
        doc.clips = [walk.id: walk]
        let goal = SceneObject(name: "Goal", collectionID: doc.rootCollectionID, transform: Transform(translation: [0.5, 1.4, 0.4]), kind: .empty)
        doc.objects[goal.id] = goal
        doc.objectOrder.append(goal.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(goal.id)
        let rig = try XCTUnwrap(doc.skeletons[made.skeletonID]), hand = try XCTUnwrap(rig.joints.first { $0.name.lowercased().contains("hand") })
        doc.skeletons[rig.id]?.ikConstraints.append(IKConstraint(name: "Reach", endEffectorJointID: hand.id, chainLength: 2, targetObjectID: goal.id))
        // The goal wanders through all of the frames, so that no stretch is still.
        walk.tracks.append(AnimationTrack(target: .objectTranslation(goal.id), keyframes: stride(from: 0, through: 1000, by: 25).map { frame in
            let turn = Double(frame) * 0.043
            return Keyframe(tick: walk.tick(atFrame: frame), value: .vec3([0.45 + 0.15 * sin(turn), 1.3 + 0.2 * cos(1.7 * turn), 0.3 + 0.1 * sin(2.3 * turn)]), interpolation: .cubicHermite)
        }))
        doc.clips[walk.id] = walk
        var steps = [Double](), clock = ContinuousClock.now
        let start = clock
        var slowest = Duration.zero
        let result = try MotionKeys.make([.bones(rig.id)], in: doc, options: .init(clipID: walk.id)) {
            steps.append($0)
            slowest = max(slowest, .now - clock)
            clock = .now
        }
        print("MOTIONKEYS 1000 frames, \(rig.joints.count) bones: \(start.duration(to: .now)), \(result.sampled) -> \(result.keys) keys, \(result.worst?.error ?? 0) m off, longest silence \(slowest)")
        XCTAssertEqual(steps, steps.sorted(), "The bar never runs backwards.")
        XCTAssertGreaterThan(steps.count, 100)
        XCTAssertLessThanOrEqual(try XCTUnwrap(result.worst).error, 0.001)
        XCTAssertGreaterThan(result.worst?.error ?? 0, 1e-6, "It really moves.")
        XCTAssertLessThan(slowest, .seconds(2), "Cancel answers quickly.")
    }
}
