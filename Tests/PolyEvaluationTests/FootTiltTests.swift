import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// A foot that tilts with the ground: heel and toes stay on a slope, and characters without the setting stay as they are.
final class FootTiltTests: XCTestCase {
    /// One leg with a shoe. The ankle is 0.1 m above the sole, 0.06 m in front of the heel and 0.2 m behind the toes.
    struct Walker {
        var doc = DocumentSnapshot.makeEmpty()
        let hips = JointID(), thigh = JointID(), shin = JointID(), foot = JointID(), rig = SkeletonID()
        private(set) var goal = ObjectID(), shoe = ObjectID(), ground = ObjectID()
        static let heel = SIMD3<Double>(0, 0, -0.06), toe = SIMD3<Double>(0, 0, 0.2)

        init(ground mesh: MeshHandle, at place: Transform = .identity) {
            var bones = SkeletonResource(id: rig, name: "Leg Rig", joints: [
                JointNode(id: hips, name: "Hips", restLocalTransform: Transform(translation: [0, 0.9, 0]), boneLength: 0.2),
                JointNode(id: thigh, name: "Thigh", parentJointID: hips, restLocalTransform: Transform(rotation: Quatd(axis: [1, 0, 0], angleDegrees: 174)), boneLength: 0.4),
                JointNode(id: shin, name: "Shin", parentJointID: thigh, restLocalTransform: Transform(translation: [0, 0.4, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: 12)), boneLength: 0.4),
                JointNode(id: foot, name: "Foot", parentJointID: shin, restLocalTransform: Transform(translation: [0, 0.4, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: -100)), boneLength: 0.2)])
            bones.recomputeInverseBindMatrices()
            let ankle = bones.restWorldMatrices()[foot]!.transformPoint(.zero)
            // The sole of the shoe lies 0.1 below the ankle.
            let box = MeshHandle.cube(size: [0.1, 0.12, 0.26])
            let mesh2 = box.deformed(to: box.vertices.map { SIMD3($0.position.x, $0.position.y - 0.04, $0.position.z + 0.07) + ankle })!
            var weights = [UInt64: VertexSkinInfluence]()
            for vertex in mesh2.vertices { weights[vertex.id] = VertexSkinInfluence(jointIndices: [3, 0, 0, 0], weights: [1, 0, 0, 0]) }
            func add(_ name: String, _ kind: ObjectKind, _ place: Transform = .identity) -> ObjectID {
                let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: place, kind: kind)
                doc.objects[object.id] = object
                doc.objectOrder.append(object.id)
                doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
                return object.id
            }
            doc.meshes = [mesh.meshID: mesh, mesh2.meshID: mesh2]
            ground = add("Ground", .mesh(.init(meshID: mesh.meshID)), place)
            shoe = add("Walker", .mesh(.init(meshID: mesh2.meshID, skinBinding: MeshSkinBinding(skeletonID: rig, vertexWeights: weights))))
            goal = add("Foot Goal", .empty, Transform(translation: ankle))
            bones.ikConstraints = [IKConstraint(name: "Left Foot", endEffectorJointID: foot, chainLength: 2, targetObjectID: goal, poleTargetPosition: [0, 0.5, 3])]
            doc.skeletons = [rig: bones]
        }

        var still: ObjectRuleSetup.Moment { .init(clipID: nil, frame: 0) }
        var joints: SkeletonResource { get { doc.skeletons[rig]! } set { doc.skeletons[rig] = newValue } }

        /// What the canvas and the agents' tool do.
        mutating func plant(way: SurfaceRule.Way = .rest) throws {
            let planted = try FootTilt.planting(SurfaceRule(way: way), goal, on: ground, in: doc, at: still)
            XCTAssertEqual(planted.legs.count, 1)
            let commands = [DocumentCommand.addConstraint(objectID: goal, constraint: ObjectConstraint(kind: .rule(.surface(planted.rule, on: ground))))]
                + planted.legs.map { .setIKConstraint(skeletonID: $0.rig, constraint: $0.goal) }
            doc = try DocumentReducer.apply(command: .batch(commands: commands, label: "Plant"), to: doc, selection: SelectionState(), nextRevision: doc.revision + 1).get().snapshot
        }

        mutating func move(_ target: TrackTarget, _ keys: [(frame: Int, value: KeyframeValue)]) {
            var clip = doc.clips.values.first ?? AnimationClip(name: "Walk", startFrame: 0, endFrame: 48)
            clip.tracks.append(AnimationTrack(target: target, keyframes: keys.map { Keyframe(tick: clip.tick(atFrame: $0.frame), value: $0.value, interpolation: .linear) }))
            doc.clips = [clip.id: clip]
            doc.renderSettings.activeClipID = clip.id
        }

        func skeleton(_ frame: Int = 0, _ evaluator: SceneEvaluator = SceneEvaluator(), line: UInt = #line) throws -> EvaluatedSkeleton {
            let packet = evaluator.evaluate(snapshot: doc, frame: frame)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics.map(\.message))", line: line)
            return try XCTUnwrap(packet.skeletons.first { $0.id == rig }, line: line)
        }

        /// Heel, toe and ankle as the skin shows them.
        func sole(_ frame: Int = 0, _ evaluator: SceneEvaluator = SceneEvaluator(), line: UInt = #line) throws -> (heel: SIMD3<Double>, toe: SIMD3<Double>, ankle: SIMD3<Double>) {
            let now = try skeleton(frame, evaluator, line: line), bend = now.jointWorldMatrices[foot]! * now.jointInverseBindMatrices[foot]!
            let rest = joints.restWorldMatrices()[foot]!.transformPoint(.zero), down = SIMD3(0, -0.1, 0)
            // The skin is bound where the armature was made. A carrier is part of the bind matrices.
            let home = doc.rigPlace(of: joints) ?? matrix_identity_double4x4
            func at(_ p: SIMD3<Double>) -> SIMD3<Double> { bend.transformPoint(home.transformPoint(rest + p)) }
            return (at(Self.heel + down), at(Self.toe + down), at(.zero))
        }
    }

    /// High enough for the leg, which is 0.8 m long, to reach everywhere.
    private static let steep = Transform(translation: [0, 0, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: 15) * Quatd(axis: [0, 0, 1], angleDegrees: 10))
    private static func slab() -> MeshHandle { .cube(size: [12, 0.2, 12]) }
    /// Height above the top of the slab, at a right angle to it.
    private func above(_ p: SIMD3<Double>, _ place: Transform) -> Double { place.matrix.inverse.transformPoint(p).y - 0.1 }

    /// Neither end of the foot lifts off or sinks in, on level ground and on a slope, standing and walking.
    func testHeelAndToeStayOnASlope() throws {
        for place in [.identity, Self.steep, Transform(translation: [0, 0, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: -20))] {
            var w = Walker(ground: Self.slab(), at: place)
            try w.plant()
            guard case .rule(.surface(let rule, _)) = w.doc.objects[w.goal]?.constraints.first?.kind else { return XCTFail() }
            XCTAssertTrue(rule.leans)
            XCTAssertEqual(rule.gap, 0.1, accuracy: 1e-9)
            XCTAssertEqual(rule.width, 0.26, accuracy: 1e-9)
            w.move(.objectTranslation(w.goal), [(0, .vec3([-0.05, 0.2, -0.1])), (48, .vec3([0.05, 0.3, 0.15]))])
            let evaluator = SceneEvaluator()
            for frame in stride(from: 0, through: 48, by: 8) {
                let sole = try w.sole(frame, evaluator)
                XCTAssertEqual(above(sole.heel, place), 0, accuracy: 1e-6, "heel, frame \(frame)")
                XCTAssertEqual(above(sole.toe, place), 0, accuracy: 1e-6, "toe, frame \(frame)")
                XCTAssertLessThan(simd_distance(sole.ankle, try XCTUnwrap(evaluator.evaluate(snapshot: w.doc, frame: frame).worldMatrices[w.goal]).transformPoint(.zero)), 1e-6)
            }
        }
    }

    /// On soft hills the sole follows the ground as well as a flat sole can.
    func testTheFootFollowsUnevenGround() throws {
        var w = Walker(ground: try ObjectRuleTests.hills(), at: Transform(translation: [0, -1, 0]))
        try w.plant()
        w.move(.objectTranslation(w.goal), [(0, .vec3([-0.1, 0.1, -0.1])), (48, .vec3([0.1, 0.1, 0.15]))])
        for frame in stride(from: 0, through: 48, by: 6) {
            let sole = try w.sole(frame)
            for (name, p) in [("heel", sole.heel), ("toe", sole.toe)] {
                XCTAssertEqual(p.y - (ObjectRuleTests.hill(p.x, p.z) - 1), 0, accuracy: 0.012, "\(name), frame \(frame)")
            }
        }
    }

    /// Without the setting nothing changes, whatever the goal does.
    func testCharactersWithoutTheSettingStayTheSame() throws {
        var w = Walker(ground: Self.slab(), at: Self.steep)
        let before = try w.skeleton()
        w.doc.objects[w.goal]?.transform.rotation = Quatd(axis: [1, 2, 3], angleDegrees: 70)
        XCTAssertEqual(try w.skeleton().jointWorldMatrices, before.jointWorldMatrices)
        // Switched on, it starts from what is there, so nothing jumps.
        w.joints.ikConstraints[0] = try FootTilt.tilting(w.joints.ikConstraints[0], of: w.rig, in: w.doc, at: w.still)
        let rest = w.joints.restWorldMatrices()[w.foot]!
        XCTAssertLessThan(SkinningEvaluator.extractRotation(try w.skeleton().jointWorldMatrices[w.foot]!).angularDistanceRadians(to: SkinningEvaluator.extractRotation(rest)), 1e-9)
    }

    /// The heel of a keyed walk still rolls up, and hips that sway do not lift a planted foot.
    func testKeysOfTheFootAndTheHipsKeepTheirMeaning() throws {
        var w = Walker(ground: Self.slab(), at: Self.steep)
        try w.plant()
        w.move(.jointRotation(w.rig, w.hips), [(0, .quat(.identity)), (48, .quat(Quatd(axis: [0, 0, 1], angleDegrees: 8)))])
        for frame in [0, 24, 48] {
            let sole = try w.sole(frame)
            XCTAssertEqual(above(sole.heel, Self.steep), 0, accuracy: 1e-6)
            XCTAssertEqual(above(sole.toe, Self.steep), 0, accuracy: 1e-6)
        }
        let flat = w.joints.joints.first { $0.id == w.foot }!.restLocalTransform.rotation
        w.move(.jointRotation(w.rig, w.foot), [(0, .quat(flat)), (48, .quat(flat * Quatd(axis: [1, 0, 0], angleDegrees: 30)))])
        let first = try w.sole(0), rolled = try w.sole(48)
        XCTAssertEqual(above(first.heel, Self.steep), 0, accuracy: 1e-6)
        let along = simd_normalize(rolled.toe - rolled.heel), up = Self.steep.matrix.transformDirection([0, 1, 0])
        XCTAssertEqual(abs(asin(simd_dot(along, up))) * 180 / .pi, 30, accuracy: 1e-6, "The roll counts from the slope.")
    }

    /// A leg that has a pose of its own gives the foot its turn, and the slope comes on top.
    func testAKeyedLegTiltsOnTop() throws {
        var w = Walker(ground: Self.slab(), at: Self.steep)
        let bend = Quatd(axis: [1, 0, 0], angleDegrees: 25), thigh = w.joints.joints[1].restLocalTransform.rotation
        w.move(.jointRotation(w.rig, w.thigh), [(0, .quat(thigh)), (48, .quat(thigh * bend))])
        var free = w
        free.joints.ikConstraints = []
        try w.plant()
        for frame in [0, 24, 48] {
            let keyed = SkinningEvaluator.extractRotation(try free.skeleton(frame).jointWorldMatrices[w.foot]!)
            let tilted = SkinningEvaluator.extractRotation(try w.skeleton(frame).jointWorldMatrices[w.foot]!)
            let lean = SkinningEvaluator.extractRotation(try XCTUnwrap(SceneEvaluator().evaluate(snapshot: w.doc, frame: frame).worldMatrices[w.goal]))
            XCTAssertLessThan(tilted.angularDistanceRadians(to: lean * keyed), 1e-7)
        }
    }

    /// The same result when other bones have rules, when something carries the character, and when it was moved into world space for a file.
    func testRelationsAndCarriedCharactersAgree() throws {
        var w = Walker(ground: Self.slab(), at: Self.steep)
        try w.plant()
        let plain = try w.sole()
        var related = w
        var authoring = RigAuthoring()
        authoring.relations = [BoneRelation(jointID: w.hips, kind: .limitRotation(minDegrees: [-90, -90, -90], maxDegrees: [90, 90, 90]))]
        related.joints.rigAuthoring = authoring
        let other = try related.sole()
        XCTAssertLessThan(simd_distance(plain.toe, other.toe), 1e-9)
        XCTAssertLessThan(simd_distance(plain.heel, other.heel), 1e-9)

        // Turned about and standing elsewhere, on the same slope, with the setting made there.
        var carried = Walker(ground: Self.slab(), at: Self.steep)
        let spot = Transform(translation: [0.4, 0.1, -0.3], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 130))
        carried.joints.carrier = RigCarrier(objectID: carried.shoe, inverse: .identity)
        carried.doc.objects[carried.shoe]?.transform = spot
        let ankle = carried.doc.objects[carried.goal]!.transform.translation
        carried.doc.objects[carried.goal]?.transform = Transform(translation: spot.matrix.transformPoint(ankle))
        try carried.plant()
        let sole = try carried.sole()
        XCTAssertEqual(above(sole.heel, Self.steep), 0, accuracy: 1e-6)
        XCTAssertEqual(above(sole.toe, Self.steep), 0, accuracy: 1e-6)
        let settled = try carried.doc.settlingRigs()
        let packet = SceneEvaluator().evaluate(snapshot: settled, frame: 0), was = try carried.skeleton()
        let now = try XCTUnwrap(packet.skeletons.first).jointWorldMatrices[w.foot] ?? XCTUnwrap(packet.skeletons.first).jointWorldMatrices[carried.foot]!
        XCTAssertLessThan(SkinningEvaluator.extractRotation(now).angularDistanceRadians(to: SkinningEvaluator.extractRotation(was.jointWorldMatrices[carried.foot]!)), 1e-7)
    }

    /// Half the strength tilts half, and changing between keys and the goal does not move the foot.
    func testStrengthAndHandoff() throws {
        var w = Walker(ground: Self.slab(), at: Self.steep)
        try w.plant()
        let worlds = SceneEvaluator().evaluate(snapshot: w.doc, frame: 0).worldMatrices, full = try w.skeleton(), id = w.joints.ikConstraints[0].id
        let free = try SkinningEvaluator.matchIK(w.joints, constraintID: id, weight: 0, objectWorldMatrices: worlds)
        XCTAssertEqual(free.ikConstraints[0].weight, 0)
        let back = try SkinningEvaluator.matchIK(free, constraintID: id, weight: 1, objectWorldMatrices: worlds)
        for rig in [free, back] {
            var copy = w
            copy.joints = rig
            let now = try copy.skeleton()
            XCTAssertLessThan(SkinningEvaluator.extractRotation(now.jointWorldMatrices[w.foot]!).angularDistanceRadians(to: SkinningEvaluator.extractRotation(full.jointWorldMatrices[w.foot]!)), 1e-3)
        }
    }

    /// Only feet start to tilt by themselves. A lost goal takes the setting with it, and a hand keeps its turn.
    func testWhoTilts() throws {
        var w = Walker(ground: Self.slab())
        XCTAssertEqual(FootTilt.feet(reachingFor: w.goal, in: w.doc).count, 1)
        XCTAssertEqual(FootTilt.feet(reachingFor: w.ground, in: w.doc).count, 0)
        XCTAssertEqual(try FootTilt.planting(SurfaceRule(), w.ground, on: w.goal, in: w.doc, at: w.still).rule, SurfaceRule())
        XCTAssertThrowsError(try FootTilt.tilting(IKConstraint(endEffectorJointID: w.foot), of: w.rig, in: w.doc, at: w.still))
        try w.plant()
        var goal = w.joints.ikConstraints[0]
        XCTAssertNotNil(goal.flatTurn)
        goal.targetObjectID = nil
        XCTAssertNil(goal.flatTurn)
        // An arm that hangs in the air.
        var h = HeroScene()
        let handle = SceneObject(name: "Handle", collectionID: h.doc.rootCollectionID, kind: .empty)
        h.doc.objects[handle.id] = handle
        h.doc.objectOrder.append(handle.id)
        let arm = h.rig.id, hand = h.hand
        h.doc.skeletons[arm]?.ikConstraints = [IKConstraint(name: "Arm", endEffectorJointID: hand, chainLength: 2, targetObjectID: handle.id)]
        XCTAssertTrue(FootTilt.feet(reachingFor: handle.id, in: h.doc).isEmpty)
        // A turn that is none is refused.
        var bad = w.joints.ikConstraints[0]
        bad.flatTurn = Quatd(x: 0, y: 0, z: 0, w: 0)
        XCTAssertThrowsError(try DocumentReducer.apply(command: .setIKConstraint(skeletonID: w.rig, constraint: bad), to: w.doc, selection: SelectionState()).get())
    }

    /// Every way of getting there gives the same height, and switching never moves a standing foot: on an object, on a level floor, and between them.
    func testSwitchingNeverMovesAStandingFoot() throws {
        let block = MeshHandle.cube(size: [0.02, 0.06, 0.02])
        for (floor, extra, control) in [(0.0, 0.0, false), (0.15, 0.03, false), (0.15, 0.03, true)] {
            var w = Walker(ground: Self.slab(), at: Transform(translation: [0, -0.1, 0]))
            if control {
                w.doc.meshes[block.meshID] = block
                w.doc.objects[w.goal]?.kind = .mesh(.init(meshID: block.meshID))
            }
            let clean = w.doc, home = try XCTUnwrap(clean.objects[w.goal]).transform.translation.y
            func height(_ rule: SurfaceRule, _ ground: ObjectID?) throws -> Double {
                var doc = w.doc
                doc.objects[w.goal]?.constraints = [ObjectConstraint(kind: .rule(.surface(rule, on: ground)))]
                return try XCTUnwrap(SceneEvaluator().evaluate(snapshot: doc, frame: 0).worldMatrices[w.goal]).transformPoint(.zero).y
            }
            for start in [w.ground, nil] {
                for way in SurfaceRule.Way.allCases {
                    // Whichever way it was planted, its sole is on the ground.
                    var rule = try FootTilt.planting(SurfaceRule(way: way), w.goal, on: start, in: clean, at: w.still).rule
                    XCTAssertEqual(try height(rule, start), way == .neverThrough ? max(0.1, home) : 0.1, accuracy: 1e-9, "\(way)")
                    // A person's own floor and gap are kept as well.
                    rule.gap += extra
                    if start == nil, way != .ride { rule.level = floor }
                    let stands = 0.1 + extra + (start == nil && way != .ride ? floor : 0)
                    var ground = start, steps = [(SurfaceRule.Way, ObjectID?)]()
                    for next in SurfaceRule.Way.allCases + [.ride, .rest, way] { steps.append((next, start)) }
                    if start != nil { steps += [(.rest, nil), (.ride, nil), (.ride, start), (.rest, start), (.ride, start), (.ride, nil), (.rest, nil), (way, start)] }
                    let first = rule
                    for (next, new) in steps {
                        var changed = rule
                        changed.way = next
                        rule = try FootTilt.keepingHeight(changed, on: new, after: rule, on: ground, w.goal, in: clean, at: w.still)
                        ground = new
                        // Never through leaves what is above the ground alone, and the goal starts there.
                        XCTAssertEqual(try height(rule, ground), next == .neverThrough ? max(stands, home) : stands, accuracy: 1e-9, "planted: \(way), now: \(next), \(ground == nil ? "level floor" : "object")")
                    }
                    XCTAssertEqual(rule.gap, first.gap, accuracy: 1e-9, "Back again, nothing is left over.")
                }
            }
        }
        // Things that are no feet keep their numbers.
        let w = Walker(ground: Self.slab()), rule = SurfaceRule(way: .rest, gap: 0.2, level: 0.1)
        var ride = rule
        ride.way = .ride
        XCTAssertEqual(try FootTilt.keepingHeight(ride, on: nil, after: rule, on: nil, w.shoe, in: w.doc, at: w.still), ride)
    }

    /// The feet of a made character: both legs, the sole taken from its skin.
    func testFeetOfAMadeCharacter() throws {
        let empty = DocumentSnapshot.makeEmpty(), made = try empty.characterCommand(CharacterBody(.hero), name: "Hero", at: .zero, turn: 0, moves: .init())
        var doc = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
        let rig = try XCTUnwrap(doc.skeletons[made.skeletonID])
        let legs = rig.ikConstraints.filter { FootTilt.isFoot($0, of: rig) }
        XCTAssertEqual(legs.count, 2, "\(rig.ikConstraints.map(\.name))")
        for leg in legs {
            let sole = try XCTUnwrap(FootTilt.sole(of: leg, on: rig.id, in: doc))
            XCTAssertTrue((0.02...0.2).contains(sole.height), "\(leg.name): \(sole)")
            XCTAssertTrue((0.15...0.45).contains(sole.length), "\(leg.name): \(sole)")
        }

        // The ready walk goes up a slope: every foot is as high above it as it was above the floor.
        let walk = try XCTUnwrap(made.moves.first { $0.name.hasSuffix("Walk") }).clipID, clip = try XCTUnwrap(doc.clips[walk])
        let flat = doc, slope = Transform(rotation: Quatd(axis: [1, 0, 0], angleDegrees: -8) * Quatd(axis: [0, 0, 1], angleDegrees: 6)), slab = MeshHandle.cube(size: [20, 0.2, 20])
        let ground = SceneObject(name: "Slope", collectionID: doc.rootCollectionID, transform: Transform(translation: slope.matrix.transformPoint([0, -0.1, 0]), rotation: slope.rotation),
                                 kind: .mesh(.init(meshID: slab.meshID)))
        doc = try DocumentReducer.apply(command: .addObject(object: ground, mesh: slab), to: doc, selection: .init()).get().snapshot
        let start = doc, up = slope.matrix.transformDirection([0, 1, 0])
        // Chosen at once, or first put on the ground and then switched to riding.
        for way in [SurfaceRule.Way.ride, .rest] {
            doc = start
            for leg in legs {
                let goal = try XCTUnwrap(leg.targetObjectID, "The walk moves the goals.")
                var planted = try FootTilt.planting(SurfaceRule(way: way), goal, on: ground.id, in: doc, at: .init(clipID: walk, frame: clip.startFrame))
                XCTAssertEqual(planted.legs.map(\.goal.id), [leg.id])
                var ride = planted.rule
                ride.way = .ride
                planted.rule = try FootTilt.keepingHeight(ride, on: ground.id, after: planted.rule, on: ground.id, goal, in: doc, at: .init(clipID: walk, frame: clip.startFrame))
                let commands = [DocumentCommand.addConstraint(objectID: goal, constraint: ObjectConstraint(kind: .rule(.surface(planted.rule, on: ground.id))))] + planted.legs.map { .setIKConstraint(skeletonID: $0.rig, constraint: $0.goal) }
                doc = try DocumentReducer.apply(command: .batch(commands: commands, label: "Plant"), to: doc, selection: .init()).get().snapshot
            }
            for frame in stride(from: clip.startFrame, through: clip.endFrame, by: 3) {
                for leg in legs {
                    let before = try lowest(leg, rig.id, flat, walk, frame) { $0.y }, after = try lowest(leg, rig.id, doc, walk, frame) { simd_dot($0, up) }
                    XCTAssertEqual(after, before, accuracy: 0.012, "\(leg.name), \(way), frame \(frame)")
                }
            }
        }
        // Over a level floor without an object, the walk stays as high as it is.
        let level = try FootTilt.planting(SurfaceRule(way: .ride), try XCTUnwrap(legs[0].targetObjectID), on: nil, in: start, at: .init(clipID: walk, frame: clip.startFrame)).rule
        XCTAssertEqual(level.gap, 0, accuracy: 0.012)
        XCTAssertEqual(level.level, 0)
    }

    /// The lowest point of the skin that follows a foot, on screen.
    private func lowest(_ leg: IKConstraint, _ rig: SkeletonID, _ doc: DocumentSnapshot, _ clip: ClipID, _ frame: Int, _ height: (SIMD3<Double>) -> Double) throws -> Double {
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip, frame: frame)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics.map(\.message))")
        let instance = try XCTUnwrap(packet.instances.first { doc.objects[$0.objectID]?.kind.meshData?.skinBinding?.skeletonID == rig })
        let skin = try XCTUnwrap(doc.objects[instance.objectID]?.kind.meshData?.skinBinding), mesh = try XCTUnwrap(packet.meshes[instance.contentKey]?.meshHandle)
        let world = try XCTUnwrap(packet.worldMatrices[instance.objectID]), joints = try XCTUnwrap(doc.skeletons[rig]).joints
        let foot = Set(joints.indices.filter { joints[$0].id == leg.endEffectorJointID || joints[$0].parentJointID == leg.endEffectorJointID })
        return try XCTUnwrap(withExtendedLifetime(mesh) { mesh.vertices.compactMap { vertex -> Double? in
            guard let influence = skin.vertexWeights[vertex.id], (0..<4).contains(where: { influence.weights[$0] > 0.95 && foot.contains(Int(influence.jointIndices[$0])) }) else { return nil }
            return height(world.transformPoint(SIMD3(vertex.position.x, vertex.position.y, vertex.position.z)))
        }.min() })
    }
}
