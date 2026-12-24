import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// A character of one box per bone (hips, arm, hand) and a sword.
struct HeroScene {
    var doc = DocumentSnapshot.makeEmpty()
    var rig = SkeletonResource(name: "Hero Rig")
    let hero: ObjectID
    let sword: ObjectID
    let hips = JointID(), arm = JointID(), hand = JointID()

    init(sword place: Transform = Transform(translation: [2.3, 1.1, 0.2], rotation: .fromEulerXYZDegrees([20, 40, 60]), scale: [0.1, 1, 0.2])) {
        rig.joints = [
            JointNode(id: hips, name: "Hips", restLocalTransform: Transform(translation: [0, 1, 0]), boneLength: 1),
            JointNode(id: arm, name: "Arm", parentJointID: hips, restLocalTransform: Transform(translation: [0, 1, 0], rotation: .fromEulerXYZDegrees([0, 0, -90])), boneLength: 1),
            JointNode(id: hand, name: "Hand.R", parentJointID: arm, restLocalTransform: Transform(translation: [0, 1, 0], rotation: .fromEulerXYZDegrees([0, 25, 10])), boneLength: 0.3)
        ]
        rig.recomputeInverseBindMatrices()
        let mesh = MeshHandle.cube(size: SIMD3(repeating: 0.5)), meshID = MeshID(), bladeID = MeshID()
        var weights = [UInt64: VertexSkinInfluence]()
        for vertex in mesh.vertices { weights[vertex.id] = VertexSkinInfluence(jointIndices: [2, 0, 0, 0], weights: [1, 0, 0, 0]) }
        let body = SceneObject(name: "Hero", collectionID: doc.rootCollectionID, kind: .mesh(MeshObjectData(meshID: meshID,
            skinBinding: MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights))))
        let blade = MeshHandle.cube(size: .one)
        let prop = SceneObject(name: "Sword", collectionID: doc.rootCollectionID, transform: place, kind: .mesh(MeshObjectData(meshID: bladeID)))
        (hero, sword) = (body.id, prop.id)
        doc.meshes = [meshID: mesh, bladeID: blade]
        doc.objects = [body.id: body, prop.id: prop]
        doc.objectOrder = [prop.id, body.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
        doc.skeletons = [rig.id: rig]
    }

    func link(_ joint: JointID) throws -> BoneLink { try BoneAttachmentMotion.link(rig.id, joint, in: doc) }
    var still: BoneAttachmentMotion.Moment { .init(clipID: nil, frame: 0) }

    mutating func apply(_ command: DocumentCommand, file: StaticString = #filePath, line: UInt = #line) throws {
        doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState(), nextRevision: doc.revision + 1).get().snapshot
    }

    mutating func attach(_ id: ObjectID? = nil, to joint: JointID? = nil, place: BoneAttachmentMotion.Place = .keep, at moment: BoneAttachmentMotion.Moment? = nil) throws {
        try apply(.changeAttachments(BoneAttachmentMotion.attach([id ?? sword], to: link(joint ?? hand), place: place, in: doc, at: moment ?? still)))
    }

    mutating func pose(_ joint: JointID, _ degrees: SIMD3<Double>) {
        let rest = rig.joints.first { $0.id == joint }!.restLocalTransform
        doc.skeletons[rig.id]?.poseOverrides[joint] = Transform(translation: rest.translation, rotation: rest.rotation * .fromEulerXYZDegrees(degrees), scale: rest.scale)
    }

    func packet(clip: ClipID? = nil, frame: Int = 0) -> RenderPacket { SceneEvaluator().evaluate(snapshot: doc, clipID: clip, frame: frame) }

    func world(_ id: ObjectID, clip: ClipID? = nil, frame: Int = 0, file: StaticString = #filePath, line: UInt = #line) throws -> simd_double4x4 {
        let packet = packet(clip: clip, frame: frame)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)", file: file, line: line)
        return try XCTUnwrap(packet.worldMatrices[id], file: file, line: line)
    }

    /// How the character's skin at the hand maps a point of the scene at rest to now. This does not use the code under test.
    func skin(_ joint: JointID, clip: ClipID? = nil, frame: Int = 0) throws -> simd_double4x4 {
        let packet = packet(clip: clip, frame: frame), solved = try XCTUnwrap(packet.skeletons.first { $0.id == rig.id })
        return try XCTUnwrap(solved.jointWorldMatrices[joint]) * XCTUnwrap(solved.jointInverseBindMatrices[joint]) * XCTUnwrap(packet.worldMatrices[hero])
    }
}

func assertSamePlace(_ a: simd_double4x4, _ b: simd_double4x4, _ accuracy: Double = 1e-9, _ note: String = "", file: StaticString = #filePath, line: UInt = #line) {
    for corner in 0..<8 {
        let p = SIMD3<Double>(corner & 1 == 0 ? -0.5 : 0.5, corner & 2 == 0 ? -0.5 : 0.5, corner & 4 == 0 ? -0.5 : 0.5)
        XCTAssertLessThan(simd_distance(a.transformPoint(p), b.transformPoint(p)), accuracy, note, file: file, line: line)
    }
}

final class BoneAttachmentEvaluationTests: XCTestCase {
    /// The sword moves exactly like the skin of the hand, whatever moves the hand.
    func testSwordFollowsTheSkinOfTheHand() throws {
        var s = HeroScene()
        s.pose(s.arm, [10, 20, 30])
        let before = try s.world(s.sword), grip = try s.skin(s.hand)
        try s.attach()
        assertSamePlace(try s.world(s.sword), before, 1e-12, "Attaching must not move it.")
        func check(_ note: String, line: UInt = #line) throws {
            assertSamePlace(try s.world(s.sword), try s.skin(s.hand) * grip.inverse * before, 1e-9, note, line: line)
        }
        s.pose(s.arm, [-40, 15, 70])
        try check("arm turned")
        s.pose(s.hand, [0, 80, 0])
        try check("hand turned")
        s.doc.objects[s.hero]?.transform = Transform(translation: [5, 0, -2], rotation: .fromEulerXYZDegrees([0, 130, 0]))
        try check("character moved and turned")
        s.doc.objects[s.hero]?.transform.scale = [2, 1, 0.5]
        try check("character scaled unevenly")
    }

    /// A block with the same corners as the character's skinned block stays on it corner by corner, as the renderer draws both.
    /// This compares drawn points only. It holds when the character object is moved, turned and scaled unevenly.
    func testAPropStaysOnTheDrawnSkinOfAMovedTurnedAndUnevenlyScaledCharacter() throws {
        func drawn(_ s: HeroScene, _ id: ObjectID) throws -> [SIMD3<Double>] {
            let packet = s.packet(), shown = try XCTUnwrap(packet.instances.first { $0.objectID == id }), mesh = try XCTUnwrap(packet.meshes[shown.contentKey])
            return mesh.meshHandle.vertices.map { shown.worldMatrix.transformPoint(SIMD3($0.position.x, $0.position.y, $0.position.z)) }
        }
        let placed = Transform(translation: [5, 1, -2], rotation: .fromEulerXYZDegrees([15, 130, -20]), scale: [2, 1, 0.5])
        for start in [Transform.identity, placed] {
            var s = HeroScene(sword: start)
            let body = try XCTUnwrap(s.doc.objects[s.hero]?.kind.meshData), hero = s.hero, sword = s.sword
            s.doc.objects[sword]?.kind = .mesh(MeshObjectData(meshID: body.meshID))
            s.doc.objects[hero]?.transform = start
            try s.attach()
            for (arm, hand, character) in [([0, 0, 0], [0, 0, 0], start), ([-40, 15, 70], [0, 80, 0], start), ([-40, 15, 70], [30, 80, 0], placed),
                                           ([10, 0, 5], [0, 0, 45], Transform(translation: [-1, 0, 4], rotation: .fromEulerXYZDegrees([0, 45, 60]), scale: [0.5, 3, 1.5]))] as [(SIMD3<Double>, SIMD3<Double>, Transform)] {
                s.pose(s.arm, arm)
                s.pose(s.hand, hand)
                s.doc.objects[hero]?.transform = character
                let skin = try drawn(s, hero), prop = try drawn(s, sword)
                XCTAssertEqual(skin.count, 8)
                XCTAssertEqual(prop.count, 8)
                for (a, b) in zip(skin, prop) { XCTAssertLessThan(simd_distance(a, b), 1e-5) }
            }
        }
    }

    /// Handles move a held object in this frame, so a step along the red arrow is one along the red arrow, however the arm is turned.
    func testTheFrameOfAHeldObjectTurnsWithItsBone() throws {
        var s = HeroScene()
        let cart = SceneObject(name: "Cart", collectionID: s.doc.rootCollectionID, transform: Transform(rotation: .fromEulerXYZDegrees([0, 50, 0])), kind: .empty), sword = s.sword
        s.doc.objects[cart.id] = cart
        s.doc.objectOrder.append(cart.id)
        s.doc.objects[sword]?.parentID = cart.id
        try s.attach()
        s.pose(s.arm, [30, 50, 70])
        let frame = try XCTUnwrap(BoneAttachmentMotion.frames(of: [sword, s.hero], in: s.doc, at: s.still)[sword]), before = try s.world(sword)
        assertSamePlace(frame * (try XCTUnwrap(s.doc.objects[sword])).transform.matrix, before)
        s.doc.objects[sword]?.transform.translation += frame.inverse.transformDirection([0.4, 0, 0])
        assertSamePlace(try s.world(sword), Transform(translation: [0.4, 0, 0]).matrix * before)
        s.doc.objects[sword]?.constraints[0].influence = 0.5
        XCTAssertTrue(BoneAttachmentMotion.frames(of: [sword], in: s.doc, at: s.still).isEmpty, "Half held has no single frame.")
    }

    /// Half held is halfway, in the scene and not in the space of the parent.
    func testPartialInfluenceBlendsBetweenParentAndBoneInWorldSpace() throws {
        var s = HeroScene()
        let cart = SceneObject(name: "Cart", collectionID: s.doc.rootCollectionID, transform: Transform(rotation: .fromEulerXYZDegrees([0, 90, 0]), scale: SIMD3(repeating: 2)), kind: .empty)
        s.doc.objects[cart.id] = cart
        s.doc.objectOrder.append(cart.id)
        let sword = s.sword
        s.doc.objects[sword]?.parentID = cart.id
        try s.attach()
        s.pose(s.arm, [0, 0, 60])
        s.doc.objects[cart.id]?.transform.translation = [3, 1, -4]
        func place(_ influence: Double) throws -> SIMD3<Double> {
            s.doc.objects[sword]?.constraints[0].influence = influence
            return try s.world(sword).transformPoint(.zero)
        }
        let parent = try place(0), bone = try place(1)
        XCTAssertGreaterThan(simd_distance(parent, bone), 1)
        for share in [0.25, 0.5, 0.9] { XCTAssertLessThan(simd_distance(try place(share), parent + (bone - parent) * share), 1e-9, "\(share)") }
        s.doc.objects[cart.id]?.transform.translation = [30, 1, -4]
        XCTAssertLessThan(simd_distance(try place(1), bone), 1e-9, "The parent rests while the bone holds.")
    }

    func testAttachingKeepsThePlaceInEveryStartingState() throws {
        for (name, change) in [
            ("scaled character", { (s: inout HeroScene) in s.doc.objects[s.hero]?.transform = Transform(translation: [1, 2, 3], rotation: .fromEulerXYZDegrees([10, 20, 30]), scale: [2, 1, 0.5]) }),
            ("sword below the character", { s in let hero = s.hero; s.doc.objects[s.sword]?.parentID = hero }),
            ("sword with a limit", { s in s.doc.objects[s.sword]?.constraints = [.init(kind: .limitLocation(min: [2.5, 0, 0], max: nil))] })
        ] as [(String, (inout HeroScene) -> Void)] {
            var s = HeroScene()
            change(&s)
            s.pose(s.hand, [15, 0, 45])
            let before = try s.world(s.sword)
            try s.attach()
            assertSamePlace(try s.world(s.sword), before, 1e-6, name)
            let grip = try s.skin(s.hand)
            s.pose(s.arm, [0, 50, 20])
            assertSamePlace(try s.world(s.sword), try s.skin(s.hand) * grip.inverse * before, 1e-6, name)
            let held = try s.world(s.sword)
            let change = try BoneAttachmentMotion.detach([s.sword], in: s.doc, at: s.still)
            try s.apply(.changeAttachments(change))
            XCTAssertFalse(s.doc.objects[s.sword]!.isAttachedToBone)
            // A limit has the last word once nothing holds the sword.
            if name != "sword with a limit" {
                assertSamePlace(try s.world(s.sword), held, 1e-6, "Detaching a \(name)")
            }
        }
    }

    /// Scaling the character unevenly while it holds a turned sword slants the sword. An object of its own cannot be slanted.
    func testDetachingASlantedSwordSaysSo() throws {
        var s = HeroScene(sword: Transform(translation: [1, 1, 0], rotation: .fromEulerXYZDegrees([20, 30, 40])))
        try s.attach()
        s.doc.objects[s.hero]?.transform.scale = [2, 1, 0.5]
        let held = try s.world(s.sword), change = try BoneAttachmentMotion.detach([s.sword], in: s.doc, at: s.still)
        XCTAssertTrue(change.notes.contains { $0.contains("slanted") }, "\(change.notes)")
        try s.apply(.changeAttachments(change))
        XCTAssertLessThan(simd_distance(try s.world(s.sword).transformPoint(.zero), held.transformPoint(.zero)), 1e-9)
    }

    func testDetachingLeavesItWhereItIsAndUndoTakesOneStep() throws {
        var s = HeroScene()
        let start = s.doc
        try s.attach()
        XCTAssertEqual(s.doc.objects[s.sword]?.constraints.first?.name, "Hand.R")
        s.pose(s.arm, [20, 30, 40])
        let held = try s.world(s.sword)
        let history = TransactionHistory(initialSnapshot: s.doc), posed = s.doc.semanticHash()
        XCTAssertTrue(history.commit(command: .changeAttachments(try BoneAttachmentMotion.detach([s.sword], in: s.doc, at: s.still))).isCommitted)
        s.doc = history.currentSnapshot
        assertSamePlace(try s.world(s.sword), held, 1e-9)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), posed)
        XCTAssertNotEqual(start.semanticHash(), posed)
    }

    func testPlaceAtTheBonePutsTheOriginOnTheHeadAndYAlongTheBone() throws {
        var s = HeroScene()
        s.pose(s.arm, [0, 30, 50])
        try s.attach(place: .bone)
        let packet = s.packet(), solved = try XCTUnwrap(packet.skeletons.first { $0.id == s.rig.id })
        let bone = try XCTUnwrap(solved.bones.first { $0.jointID == s.hand }), world = try s.world(s.sword)
        XCTAssertLessThan(simd_distance(world.transformPoint(.zero), bone.headWorld), 1e-9)
        let up = simd_normalize(world.transformDirection(SIMD3(0, 1, 0)))
        XCTAssertLessThan(simd_distance(up, simd_normalize(bone.tailWorld - bone.headWorld)), 1e-9)
        for (column, size) in zip(0..<3, [0.1, 1, 0.2]) {
            XCTAssertEqual(simd_length(SIMD3(world[column].x, world[column].y, world[column].z)), size, accuracy: 1e-9)
        }
    }

    func testFollowsKeysLayersAndInverseKinematics() throws {
        var s = HeroScene()
        var walk = AnimationClip(name: "Walk", startFrame: 0, endFrame: 24)
        let rest = s.rig.joints[1].restLocalTransform
        walk.tracks = [AnimationTrack(target: .jointRotation(s.rig.id, s.arm), keyframes: [
            Keyframe(tick: 0, value: .quat(rest.rotation)),
            Keyframe(tick: walk.tick(atFrame: 24), value: .quat(rest.rotation * .fromEulerXYZDegrees([0, 60, 40])))])]
        s.doc.clips[walk.id] = walk
        try s.attach(at: .init(clipID: walk.id, frame: 6))
        let grip = try s.skin(s.hand, clip: walk.id, frame: 6), before = HeroScene().doc.objects.values.first { $0.name == "Sword" }!.transform.matrix
        for frame in [0, 6, 13, 24] {
            assertSamePlace(try s.world(s.sword, clip: walk.id, frame: frame), try s.skin(s.hand, clip: walk.id, frame: frame) * grip.inverse * before, 1e-9, "frame \(frame)")
        }
        // The same walk as a strip of a layered action, played late.
        var story = AnimationClip(name: "Story", startFrame: 0, endFrame: 60)
        story.action = ActionSettings(layers: [ActionLayer(name: "Moves", strips: [ActionStrip(clip: walk, start: story.tick(atFrame: 30))])])
        s.doc.clips[story.id] = story
        assertSamePlace(try s.world(s.sword, clip: story.id, frame: 43), try s.world(s.sword, clip: walk.id, frame: 13), 1e-9, "strip")

        // An arm that reaches for something.
        let goal = SceneObject(name: "Goal", collectionID: s.doc.rootCollectionID, transform: Transform(translation: [0.5, 2.5, 0.8]), kind: .empty)
        try s.apply(.addObject(object: goal))
        let reach = IKConstraint(endEffectorJointID: s.hand, chainLength: 2, targetObjectID: goal.id)
        s.doc.skeletons[s.rig.id]?.ikConstraints = [reach]
        let still = try s.skin(s.hand)
        let base = try s.world(s.sword)
        s.doc.objects[goal.id]?.transform.translation = [-0.6, 1.5, 0.7]
        XCTAssertGreaterThan(simd_distance(try s.world(s.sword).transformPoint(.zero), base.transformPoint(.zero)), 0.1)
        assertSamePlace(try s.world(s.sword), try s.skin(s.hand) * still.inverse * base, 1e-9, "inverse kinematics")
    }

    func testHandThatReachesForItsOwnSwordIsRefusedWithBothNames() throws {
        var s = HeroScene()
        try s.attach()
        let ik = IKConstraint(endEffectorJointID: s.hand, chainLength: 2, targetObjectID: s.sword)
        XCTAssertThrowsError(try s.apply(.setIKConstraint(skeletonID: s.rig.id, constraint: ik))) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.contains("“Sword” follows the bone “Hand.R”") && text.contains("“Hand.R” reaches for “Sword”"), text)
        }
        // A file that holds such a circle is reported and not drawn wrong.
        s.doc.skeletons[s.rig.id]?.ikConstraints = [ik]
        let packet = s.packet()
        XCTAssertTrue(packet.worldMatrices.isEmpty)
        let problem = try XCTUnwrap(packet.diagnostics.first { $0.code == "EVAL_CONSTRAINT_CYCLE" })
        XCTAssertTrue(problem.message.contains("“Hand.R” reaches for “Sword”"), problem.message)
    }

    func testChainOfLanternOnTheBeltAndMothOnTheLantern() throws {
        var s = HeroScene()
        let moth = SceneObject(name: "Moth", collectionID: s.doc.rootCollectionID, transform: Transform(translation: [2, 2, 2]), kind: .empty)
        try s.apply(.addObject(object: moth))
        try s.attach(to: s.hips)
        let inverse = try ChildOfMotion.inverse(snapshot: s.doc, target: s.sword, clipID: nil, frame: 0)
        try s.apply(.addConstraint(objectID: moth.id, constraint: .init(kind: .childOf(targetObjectID: s.sword, inverse: inverse))))
        let lantern = try s.world(s.sword), flight = try s.world(moth.id)
        s.pose(s.hips, [0, 90, 10])
        let moved = try s.world(s.sword)
        assertSamePlace(try s.world(moth.id), moved * lantern.inverse * flight, 1e-9)
        XCTAssertGreaterThan(simd_distance(moved.transformPoint(.zero), lantern.transformPoint(.zero)), 0.5)
    }

    func testEditingTheRestPoseKeepsTheOffsetToTheBone() throws {
        var s = HeroScene()
        try s.attach()
        let before = try s.world(s.sword), bone = try XCTUnwrap(s.packet().skeletons.first?.jointWorldMatrices[s.hand])
        s.doc.skeletons[s.rig.id]?.joints[1].restLocalTransform.translation = [0.4, 1.2, 0]
        s.doc.skeletons[s.rig.id]?.recomputeInverseBindMatrices()
        let after = try XCTUnwrap(s.packet().skeletons.first?.jointWorldMatrices[s.hand])
        assertSamePlace(try s.world(s.sword), after * bone.inverse * before, 1e-9)
    }

    func testDeletingWhatHoldsItLetsGoInOneStep() throws {
        for kind in ["character", "skeleton", "bone", "batch"] {
            var s = HeroScene()
            try s.attach()
            s.pose(s.arm, [30, 0, 60])
            let held = try s.world(s.sword)
            var fewer = s.doc.skeletons[s.rig.id]!
            fewer.joints.removeLast()
            fewer.poseOverrides[s.hand] = nil
            let command: DocumentCommand = switch kind {
            case "character": .deleteObjects(objectIDs: [s.hero], keepChildren: false)
            case "skeleton": .deleteSkeleton(skeletonID: s.rig.id)
            case "bone": .updateSkeleton(skeleton: fewer)
            default: .batch(commands: [.deleteObjects(objectIDs: [s.hero], keepChildren: false)], label: "Tidy Up")
            }
            if kind == "skeleton" || kind == "bone" {
                // The skin itself is not the subject here.
                guard case .mesh(var data) = s.doc.objects[s.hero]!.kind else { return XCTFail() }
                data.skinBinding = nil
                s.doc.objects[s.hero]?.kind = .mesh(data)
            }
            let before = s.doc.semanticHash()
            // Whoever deletes the character hears about the sword first. The others leave the sword on a bone that is missing.
            let words = ["character", "batch"].contains(kind) ? "Detach ‘Sword’ first" : "“Sword” is attached to a bone that is missing"
            XCTAssertThrowsError(try s.apply(command), kind) { XCTAssertTrue($0.localizedDescription.contains(words), "\(kind): \($0.localizedDescription)") }
            let history = TransactionHistory(initialSnapshot: s.doc)
            XCTAssertTrue(history.commit(command: BoneAttachmentMotion.releasing(command, in: s.doc, at: s.still)).isCommitted, kind)
            s.doc = history.currentSnapshot
            XCTAssertFalse(s.doc.objects[s.sword]!.isAttachedToBone)
            assertSamePlace(try s.world(s.sword), held, 1e-9, kind)
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), before, kind)
        }
    }

    func testCopies() throws {
        // A copied sword stays on the same hand and lies beside the first by its usual distance.
        var s = HeroScene()
        try s.attach()
        s.pose(s.arm, [0, 0, 45])
        let known = Set(s.doc.objects.keys)
        try s.apply(.duplicateObjects(objectIDs: [s.sword], linked: false))
        let copy = try XCTUnwrap(s.doc.objects.keys.first { !known.contains($0) })
        XCTAssertEqual(s.doc.objects[copy]?.constraints.first?.kind.attachment?.bone.characterID, s.hero)
        // Copied together, the second sword belongs to the second hero.
        var pair = HeroScene()
        try pair.attach()
        let first = Set(pair.doc.objects.keys)
        try pair.apply(.duplicateObjects(objectIDs: [pair.hero, pair.sword], linked: false))
        let new = pair.doc.objects.values.filter { !first.contains($0.id) }
        let hero = try XCTUnwrap(new.first { $0.name.hasPrefix("Hero") }), sword = try XCTUnwrap(new.first { $0.name.hasPrefix("Sword") })
        XCTAssertEqual(sword.constraints.first?.kind.attachment?.bone.characterID, hero.id)
        let a = try pair.world(pair.hero).inverse * pair.world(pair.sword), b = try pair.world(hero.id).inverse * pair.world(sword.id)
        assertSamePlace(a, b, 1e-9, "The copy holds its sword the same way.")
    }

    /// Nothing is worked out twice, and a pose that stands still costs nothing.
    func testReuse() throws {
        var s = HeroScene()
        try s.attach()
        func resolve(_ previous: TransformPlan?) throws -> TransformPlan {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: s.doc, clipID: nil, frame: 0).pose
            return try ConstraintEvaluator.resolve(snapshot: s.doc, pose: pose, previous: previous)
        }
        let first = try resolve(TransformPlan(documentID: s.doc.documentID))
        XCTAssertEqual(first.recomputed, 2)
        XCTAssertNotNil(first.skeletons[s.rig.id])
        let second = try resolve(first)
        XCTAssertEqual(second.recomputed, 0)
        s.pose(s.hand, [0, 10, 0])
        let third = try resolve(second)
        XCTAssertEqual(third.recomputed, 1, "Only the sword follows the hand.")
        // One evaluator that is used again shows the same as a fresh one.
        let evaluator = SceneEvaluator()
        for angle in [0.0, 30, 30, -20] {
            s.pose(s.arm, [0, angle, 0])
            let kept = evaluator.evaluate(snapshot: s.doc, clipID: nil, frame: 0)
            assertSamePlace(try XCTUnwrap(kept.worldMatrices[s.sword]), try s.world(s.sword), 1e-12)
        }
    }

    func testScenesWithoutAttachmentsAreUntouched() throws {
        let s = HeroScene()
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: s.doc, clipID: nil, frame: 0).pose
        let plan = try ConstraintEvaluator.resolve(snapshot: s.doc, pose: pose, previous: nil)
        XCTAssertTrue(plan.skeletons.isEmpty, "Without an attachment no skeleton is solved between objects.")
        XCTAssertFalse(s.doc.usesBoneAttachments)
        // SceneObject keeps its size, because the attachment is boxed.
        XCTAssertLessThanOrEqual(MemoryLayout<ObjectConstraintKind>.stride, 96, "Its stride before attachments came.")
        XCTAssertLessThanOrEqual(MemoryLayout<SceneObject>.size, 833, "Its size before attachments came.")
        let command = DocumentCommand.deleteObjects(objectIDs: [s.hero], keepChildren: false)
        XCTAssertEqual(BoneAttachmentMotion.releasing(command, in: s.doc, at: s.still).undoLabel, command.undoLabel)
    }

    /// 200 props on one character add less than a millisecond to a frame of an optimized build. Debug builds only print.
    func testTimingOfManyProps() throws {
        func scene(_ count: Int, attached: Bool) throws -> (DocumentSnapshot, ClipID) {
            var s = HeroScene()
            var ids = [s.sword]
            for i in 1..<count {
                let prop = SceneObject(name: "Prop \(i)", collectionID: s.doc.rootCollectionID, transform: Transform(translation: [Double(i) * 0.01, 1, 0]), kind: .empty)
                s.doc.objects[prop.id] = prop
                s.doc.objectOrder.append(prop.id)
                ids.append(prop.id)
            }
            var clip = AnimationClip(name: "Turn", startFrame: 0, endFrame: 100)
            clip.tracks = [AnimationTrack(target: .jointRotation(s.rig.id, s.arm), keyframes: [
                Keyframe(tick: 0, value: .quat(.identity)), Keyframe(tick: clip.tick(atFrame: 100), value: .quat(.fromEulerXYZDegrees([0, 90, 0])))])]
            s.doc.clips[clip.id] = clip
            if attached { try s.apply(.changeAttachments(BoneAttachmentMotion.attach(ids, to: s.link(s.hand), in: s.doc, at: s.still))) }
            return (s.doc, clip.id)
        }
        func milliseconds(_ doc: DocumentSnapshot, _ clip: ClipID) throws -> Double {
            var previous: TransformPlan?, best = Double.infinity
            for round in 0..<60 {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: clip, frame: round).pose
                let start = ContinuousClock.now
                let plan = try ConstraintEvaluator.resolve(snapshot: doc, pose: pose, previous: previous)
                best = min(best, Double((ContinuousClock.now - start).components.attoseconds) / 1e15)
                previous = plan
            }
            return best
        }
        let free = try scene(200, attached: false), held = try scene(200, attached: true)
        let a = try milliseconds(free.0, free.1), b = try milliseconds(held.0, held.1)
        print("Bone attachment timing: 200 props free \(a) ms, attached \(b) ms, extra \(b - a) ms")
        #if !DEBUG
        XCTAssertLessThan(b - a, 1)
        #endif
    }
}
