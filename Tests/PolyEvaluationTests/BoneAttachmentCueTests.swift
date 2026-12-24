import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

final class BoneAttachmentCueTests: XCTestCase {
    /// A hero whose arm swings for 48 frames.
    private func swinging(sword: Transform? = nil) -> (scene: HeroScene, clip: ClipID) {
        var s = sword.map { HeroScene(sword: $0) } ?? HeroScene()
        var clip = AnimationClip(name: "Walk", startFrame: 0, endFrame: 48)
        let rest = s.rig.joints[1].restLocalTransform
        clip.tracks = [AnimationTrack(target: .jointRotation(s.rig.id, s.arm), keyframes: [
            Keyframe(tick: 0, value: .quat(rest.rotation)),
            Keyframe(tick: clip.tick(atFrame: 24), value: .quat(rest.rotation * .fromEulerXYZDegrees([0, 60, 40]))),
            Keyframe(tick: clip.tick(atFrame: 48), value: .quat(rest.rotation * .fromEulerXYZDegrees([20, -30, 10])))])]
        s.doc.clips[clip.id] = clip
        s.doc.renderSettings.activeClipID = clip.id
        return (s, clip.id)
    }

    private func places(_ s: HeroScene, _ clip: ClipID, _ frames: some Sequence<Int>) throws -> [simd_double4x4] {
        try frames.map { try s.world(s.sword, clip: clip, frame: $0) }
    }

    func testPickedUpAndDroppedOnCue() throws {
        var (s, clip) = swinging()
        let lying = try s.world(s.sword, clip: clip, frame: 0)
        try s.apply(.changeAttachments(BoneAttachmentMotion.pickUp([s.sword], with: s.link(s.hand), in: s.doc, at: .init(clipID: clip, frame: 12))))
        for place in try places(s, clip, 0...12) { assertSamePlace(place, lying, 1e-6, "It lies still until the cue, and is taken without a jump.") }
        let grip = try s.skin(s.hand, clip: clip, frame: 12), held = try places(s, clip, 12...48)
        for (frame, place) in zip(12...48, held) { assertSamePlace(place, try s.skin(s.hand, clip: clip, frame: frame) * grip.inverse * lying, 1e-9, "frame \(frame)") }

        try s.apply(.changeAttachments(BoneAttachmentMotion.letGo([s.sword], in: s.doc, at: .init(clipID: clip, frame: 30))))
        for (a, b) in zip(try places(s, clip, 0..<12), Array(repeating: lying, count: 12)) { assertSamePlace(a, b, 1e-6) }
        for (a, b) in zip(try places(s, clip, 12...30), held) { assertSamePlace(a, b, 1e-6, "Held as before.") }
        for place in try places(s, clip, 30...48) { assertSamePlace(place, held[18], 1e-6, "It stays where it was dropped.") }
        XCTAssertNil(BoneAttachmentMotion.holder(of: s.sword, in: s.doc, at: .init(clipID: clip, frame: 5)))
        XCTAssertEqual(BoneAttachmentMotion.holder(of: s.sword, in: s.doc, at: .init(clipID: clip, frame: 20))?.jointID, s.hand)
        XCTAssertNil(BoneAttachmentMotion.holder(of: s.sword, in: s.doc, at: .init(clipID: clip, frame: 30)))

        // Picked up again, by the hips.
        let before = try places(s, clip, 0..<40)
        try s.apply(.changeAttachments(BoneAttachmentMotion.pickUp([s.sword], with: s.link(s.hips), in: s.doc, at: .init(clipID: clip, frame: 40))))
        for (a, b) in zip(try places(s, clip, 0..<40), before) { assertSamePlace(a, b, 1e-6) }
        assertSamePlace(try s.world(s.sword, clip: clip, frame: 40), held[18], 1e-6)
        XCTAssertThrowsError(try BoneAttachmentMotion.letGo([s.hero], in: s.doc, at: .init(clipID: clip, frame: 20)))
        XCTAssertThrowsError(try BoneAttachmentMotion.pickUp([s.sword], with: s.link(s.hand), in: s.doc, at: s.still), "A cue needs an animation.")
    }

    /// From one hand to another bone and from an attachment without keys.
    func testHandingOver() throws {
        var (s, clip) = swinging()
        try s.attach(at: .init(clipID: clip, frame: 0))
        let held = try places(s, clip, 0...20)
        try s.apply(.changeAttachments(BoneAttachmentMotion.pickUp([s.sword], with: s.link(s.hips), in: s.doc, at: .init(clipID: clip, frame: 20))))
        for (a, b) in zip(try places(s, clip, 0...20), held) { assertSamePlace(a, b, 1e-6) }
        assertSamePlace(try s.world(s.sword, clip: clip, frame: 44), held[20], 1e-6, "The hips stand still.")
        // A cue before that one ends where the next begins.
        let change = try BoneAttachmentMotion.pickUp([s.sword], with: s.link(s.arm), in: s.doc, at: .init(clipID: clip, frame: 10))
        XCTAssertTrue(change.notes.contains { $0.contains("frame 20") }, "\(change.notes)")
        try s.apply(.changeAttachments(change))
        XCTAssertEqual(BoneAttachmentMotion.holder(of: s.sword, in: s.doc, at: .init(clipID: clip, frame: 15))?.jointID, s.arm)
        XCTAssertEqual(BoneAttachmentMotion.holder(of: s.sword, in: s.doc, at: .init(clipID: clip, frame: 25))?.jointID, s.hips)
    }

    /// After letting go, the parent moves it again, from the place where it was dropped.
    func testTheParentCountsAgainAfterLettingGo() throws {
        var (s, clip) = swinging()
        let cart = SceneObject(name: "Cart", collectionID: s.doc.rootCollectionID, kind: .empty), sword = s.sword
        s.doc.objects[cart.id] = cart
        s.doc.objectOrder.append(cart.id)
        s.doc.objects[sword]?.parentID = cart.id
        let end = s.doc.clips[clip]!.tick(atFrame: 48)
        s.doc.clips[clip]?.tracks += [
            AnimationTrack(target: .objectTranslation(cart.id), keyframes: [Keyframe(tick: 0, value: .vec3(.zero)), Keyframe(tick: end, value: .vec3([6, 0, 3]))]),
            AnimationTrack(target: .objectRotation(cart.id), keyframes: [Keyframe(tick: 0, value: .quat(.identity)), Keyframe(tick: end, value: .quat(.fromEulerXYZDegrees([0, 100, 0])))])]
        let free = try places(s, clip, 0...48)
        try s.apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword], with: s.link(s.hand), in: s.doc, at: .init(clipID: clip, frame: 12))))
        let held = try places(s, clip, 12...48), grip = try s.skin(s.hand, clip: clip, frame: 12)
        for (frame, place) in zip(12...48, held) { assertSamePlace(place, try s.skin(s.hand, clip: clip, frame: frame) * grip.inverse * free[12], 1e-6, "The cart must not add to the hand.") }
        try s.apply(.changeAttachments(BoneAttachmentMotion.letGo([sword], in: s.doc, at: .init(clipID: clip, frame: 30))))
        for (a, b) in zip(try places(s, clip, 0...12), free) { assertSamePlace(a, b, 1e-6) }
        let base = try s.world(cart.id, clip: clip, frame: 30)
        for frame in 30...48 {
            assertSamePlace(try s.world(sword, clip: clip, frame: frame), try s.world(cart.id, clip: clip, frame: frame) * base.inverse * held[18], 1e-6, "frame \(frame)")
        }
        XCTAssertEqual(s.doc.objects[sword]?.parentID, cart.id)
    }

    /// One undo step makes the layer, a longer animation stretches it, a silent one is named, and there is never a second one.
    func testThePropsLayerIsUsedAgain() throws {
        var (s, walk) = swinging()
        var story = AnimationClip(name: "Story", startFrame: 0, endFrame: 60)
        story.action = ActionSettings(layers: [ActionLayer(name: "Moves", strips: [ActionStrip(clip: s.doc.clips[walk]!)])])
        s.doc.clips[story.id] = story
        func pick(_ s: HeroScene, _ frame: Int, _ joint: JointID) throws -> DocumentCommand {
            let ready = try BoneAttachmentMotion.withAnimation(s.doc, .init(clipID: story.id, frame: frame))
            let change = try BoneAttachmentMotion.pickUp([s.sword], with: s.link(joint), in: ready.scene, at: ready.moment)
            return .batch(commands: [ready.setup, .changeAttachments(change)].compactMap { $0 }, label: change.label)
        }
        try s.apply(pick(s, 10, s.hand))
        let before = try places(s, story.id, 0...60)
        s.doc.clips[story.id]?.endFrame = 200
        s.doc.clips[story.id]?.terminalKeyFrame = nil
        try s.apply(pick(s, 150, s.hips))
        XCTAssertEqual(s.doc.clips[story.id]?.action?.layers.map(\.name), ["Moves", "Props"])
        for (a, b) in zip(try places(s, story.id, 0...60), before) { assertSamePlace(a, b, 1e-6) }
        XCTAssertEqual(BoneAttachmentMotion.holder(of: s.sword, in: s.doc, at: .init(clipID: story.id, frame: 160))?.jointID, s.hips)
        s.doc.clips[story.id]?.action?.layers[1].muted = true
        XCTAssertThrowsError(try pick(s, 100, s.arm)) { XCTAssertTrue($0.localizedDescription.contains("“Props”"), "\($0)") }
    }

    /// The path before the cue stays the same for every kind of key, also between frames.
    func testOwnKeysBeforeTheCueStayAsTheyAre() throws {
        for mode in [InterpolationMode.step, .linear, .cubicHermite] {
            for isEased in mode == .linear ? [false, true] : [false] {
                var (s, clip) = swinging()
                let ticks = [0, 20, 40].map { s.doc.clips[clip]!.tick(atFrame: $0) }
                let keys = zip(ticks, [SIMD3<Double>(0, 0, 0), [3, 1, 0], [5, -1, 2]]).map {
                    Keyframe(tick: $0, value: .vec3($1), interpolation: mode, inTangent: mode == .cubicHermite ? [1, 2, 3] : nil, outTangent: mode == .cubicHermite ? [-2, 1, 0] : nil)
                }
                let track = AnimationTrack(target: .objectTranslation(s.sword), keyframes: keys)
                s.doc.clips[clip]?.tracks.append(track)
                if isEased {
                    s.doc.clips[clip]?.action = ActionSettings(channels: [ActionChannel(trackID: track.id, eases: [KeyEase(keyID: keys[0].id, curve: KeyEaseCurve(.cubic, .easeInOut))])])
                }
                try s.apply(.changeAttachments(BoneAttachmentMotion.pickUp([s.sword], with: s.link(s.hand), in: s.doc, at: .init(clipID: clip, frame: 6))))
                func path(_ doc: DocumentSnapshot) throws -> [simd_double4x4] {
                    try stride(from: 0, to: ticks[0] + doc.clips[clip]!.tick(atFrame: 13), by: isEased ? Int(doc.clips[clip]!.tick(atFrame: 1)) : Int(doc.clips[clip]!.tick(atFrame: 1)) / 3).map { tick in
                        try XCTUnwrap(SceneEvaluator().evaluate(snapshot: doc, clipID: clip, tick: Int64(tick)).worldMatrices[s.sword])
                    }
                }
                let before = try path(s.doc), dropped = try s.world(s.sword, clip: clip, frame: 13)
                try s.apply(.changeAttachments(BoneAttachmentMotion.letGo([s.sword], in: s.doc, at: .init(clipID: clip, frame: 13))))
                for (index, pair) in zip(try path(s.doc), before).enumerated() { assertSamePlace(pair.0, pair.1, 1e-6, "\(mode) eased \(isEased) sample \(index)") }
                assertSamePlace(try s.world(s.sword, clip: clip, frame: 13), dropped, 1e-6)
                assertSamePlace(try s.world(s.sword, clip: clip, frame: 19), dropped, 1e-6, "It lies there until its next own key.")
                XCTAssertEqual(try s.world(s.sword, clip: clip, frame: 40).transformPoint(.zero).x, 5, accuracy: 1e-9, "Later own keys stay.")
            }
        }
    }

    func testCueInAnActionWithStrips() throws {
        var (s, walk) = swinging()
        var story = AnimationClip(name: "Story", startFrame: 0, endFrame: 100)
        story.action = ActionSettings(layers: [ActionLayer(name: "Moves", strips: [ActionStrip(clip: s.doc.clips[walk]!, start: story.tick(atFrame: 20))])])
        s.doc.clips[story.id] = story
        func cue(_ s: inout HeroScene, _ frame: Int, _ change: (DocumentSnapshot, BoneAttachmentMotion.Moment) throws -> BoneAttachmentChange) throws -> Bool {
            let ready = try BoneAttachmentMotion.withAnimation(s.doc, .init(clipID: story.id, frame: frame)), change = try change(ready.scene, ready.moment)
            try s.apply(.batch(commands: [ready.setup, .changeAttachments(change)].compactMap { $0 }, label: change.label))
            return ready.setup != nil
        }
        let sword = s.sword, link = try s.link(s.hand)
        XCTAssertThrowsError(try BoneAttachmentMotion.pickUp([sword], with: link, in: s.doc, at: .init(clipID: story.id, frame: 30)), "Its own keys do not play.")
        XCTAssertTrue(try cue(&s, 30) { try BoneAttachmentMotion.pickUp([sword], with: link, in: $0, at: $1) }, "The first cue adds a layer for props.")
        XCTAssertEqual(s.doc.clips[story.id]?.action?.layers.map(\.name), ["Moves", "Props"])
        let at50 = try s.world(s.sword, clip: story.id, frame: 50), grip = try s.skin(s.hand, clip: story.id, frame: 30), lying = try s.world(s.sword, clip: story.id, frame: 0)
        let named = try BoneAttachmentMotion.pickUp([sword], with: s.link(s.arm), in: s.doc, at: .init(clipID: story.id, frame: 40)).notes
        XCTAssertTrue(named.contains { $0.contains("its layer “Props”") }, "\(named)")
        assertSamePlace(at50, try s.skin(s.hand, clip: story.id, frame: 50) * grip.inverse * lying, 1e-9)
        XCTAssertFalse(try cue(&s, 50) { try BoneAttachmentMotion.letGo([sword], in: $0, at: $1) }, "The second cue uses the same layer.")
        for frame in [50, 70, 90, 100] { assertSamePlace(try s.world(s.sword, clip: story.id, frame: frame), at50, 1e-6) }
        for frame in [0, 20, 29] { assertSamePlace(try s.world(s.sword, clip: story.id, frame: frame), lying, 1e-9) }
        XCTAssertThrowsError(try BoneAttachmentMotion.withAnimation(s.doc, .init(clipID: story.id, frame: 400)), "Nothing plays there.")
        // The walk itself has no cue.
        assertSamePlace(try s.world(s.sword, clip: walk, frame: 40), lying, 1e-9)
    }

    /// Dropping something that another strip moves would change its path before the drop, so it is refused.
    func testLettingGoOfWhatAStripMovesIsRefused() throws {
        var (s, walk) = swinging()
        let own = AnimationTrack(target: .objectTranslation(s.sword), keyframes: [Keyframe(tick: 0, value: .vec3([1, 0, 0]))])
        s.doc.clips[walk]?.tracks.append(own)
        let source = s.doc.clips[walk]!
        var story = AnimationClip(name: "Story", startFrame: 0, endFrame: 48)
        story.action = ActionSettings(layers: [ActionLayer(name: "Moves", strips: [ActionStrip(clip: source)])])
        s.doc.clips[story.id] = story
        try s.attach(at: .init(clipID: story.id, frame: 0))
        let ready = try BoneAttachmentMotion.withAnimation(s.doc, .init(clipID: story.id, frame: 20))
        XCTAssertThrowsError(try BoneAttachmentMotion.letGo([s.sword], in: ready.scene, at: ready.moment)) { XCTAssertTrue($0.localizedDescription.contains("“Walk”"), "\($0)") }
    }

    func testASceneWithoutAnimationGetsOneInTheSameStep() throws {
        var s = HeroScene()
        let ready = try BoneAttachmentMotion.withAnimation(s.doc, .init(clipID: nil, frame: 8))
        let change = try BoneAttachmentMotion.pickUp([s.sword], with: s.link(s.hand), in: ready.scene, at: ready.moment)
        try s.apply(.batch(commands: [XCTUnwrap(ready.setup), .changeAttachments(change)], label: change.label))
        XCTAssertEqual(s.doc.clips.count, 1)
        XCTAssertEqual(BoneAttachmentMotion.holder(of: s.sword, in: s.doc, at: ready.moment)?.jointID, s.hand)
    }
}
