import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// Rules between objects in whole scenes: what someone sees in the canvas and in a render.
final class ObjectRuleTests: XCTestCase {
    struct Stage {
        var doc = DocumentSnapshot.makeEmpty()

        @discardableResult
        mutating func add(_ name: String, _ place: Transform = .identity, mesh: MeshHandle? = nil, parent: ObjectID? = nil, rules: [ObjectConstraint] = []) -> ObjectID {
            var kind = ObjectKind.empty
            if let mesh {
                let id = MeshID()
                doc.meshes[id] = mesh
                kind = .mesh(MeshObjectData(meshID: id))
            }
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, parentID: parent, transform: place, kind: kind, constraints: rules)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
            return object.id
        }

        mutating func modify(_ id: ObjectID, _ modifiers: [ModifierSpec]) {
            guard var data = doc.objects[id]?.kind.meshData else { return XCTFail("No mesh") }
            data.modifiers = modifiers
            doc.objects[id]?.kind = .mesh(data)
        }

        /// Keys on frames of a clip that lasts 48 frames.
        mutating func move(_ target: TrackTarget, _ keys: [(frame: Int, value: KeyframeValue)]) {
            var clip = doc.clips.values.first ?? AnimationClip(name: "Motion", startFrame: 0, endFrame: 48)
            clip.tracks.append(AnimationTrack(target: target, keyframes: keys.map { Keyframe(tick: clip.tick(atFrame: $0.frame), value: $0.value, interpolation: .linear) }))
            doc.clips = [clip.id: clip]
            doc.renderSettings.activeClipID = clip.id
        }

        func packet(_ frame: Int = 0, _ evaluator: SceneEvaluator = SceneEvaluator()) -> RenderPacket { evaluator.evaluate(snapshot: doc, frame: frame) }

        func world(_ id: ObjectID, _ frame: Int = 0, _ evaluator: SceneEvaluator = SceneEvaluator(), line: UInt = #line) throws -> simd_double4x4 {
            let packet = packet(frame, evaluator)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics.map(\.message))", line: line)
            return try XCTUnwrap(packet.worldMatrices[id], line: line)
        }

        func place(_ id: ObjectID, _ frame: Int = 0, _ evaluator: SceneEvaluator = SceneEvaluator(), line: UInt = #line) throws -> SIMD3<Double> {
            try world(id, frame, evaluator, line: line).transformPoint(.zero)
        }

        mutating func apply(_ command: DocumentCommand) throws {
            doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState(), nextRevision: doc.revision + 1).get().snapshot
        }
    }

    static func rule(_ rule: ObjectRule, _ influence: Double = 1, bone: BoneLink? = nil) -> ObjectConstraint {
        ObjectConstraint(influence: influence, kind: .rule(rule), targetBone: bone)
    }

    /// Hills up to 1.6 m high, 20 m wide.
    static func hill(_ x: Double, _ z: Double) -> Double { 0.8 + 0.5 * sin(x * 0.9) + 0.3 * cos(z * 1.3) }
    static func hills(_ parts: UInt32 = 200) throws -> MeshHandle {
        let flat = MeshHandle.plane(width: 20, depth: 20, segX: parts, segZ: parts)
        return try XCTUnwrap(flat.deformed(to: flat.vertices.map { SIMD3($0.position.x, hill($0.position.x, $0.position.z), $0.position.z) }))
    }

    private func assertClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ accuracy: Double = 1e-9, _ note: String = "", line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), accuracy, "\(a) is not \(b). \(note)", line: line)
    }

    // MARK: - The three jobs

    /// The foot walks across with keys that know nothing about the hills.
    func testAFootStaysOnUnevenGround() throws {
        var s = Stage()
        let ground = s.add("Hills", mesh: try Self.hills())
        let foot = s.add("Foot", rules: [Self.rule(.surface(.init(way: .ride, gap: 0.05, leans: true), on: ground))])
        s.move(.objectTranslation(foot), [(0, .vec3([-6, 0, -2])), (24, .vec3([0, 0.3, 0])), (48, .vec3([6, 0, 3]))])
        let evaluator = SceneEvaluator()
        for frame in stride(from: 0, through: 48, by: 4) {
            let world = try s.world(foot, frame, evaluator), p = world.transformPoint(.zero), lift = 0.3 * (1 - abs(Double(frame) - 24) / 24)
            let h = 1e-4, slope = simd_normalize(SIMD3(-(Self.hill(p.x + h, p.z) - Self.hill(p.x - h, p.z)) / (2 * h), 1, -(Self.hill(p.x, p.z + h) - Self.hill(p.x, p.z - h)) / (2 * h)))
            XCTAssertEqual(p.y, Self.hill(p.x, p.z) + 0.05 / slope.y + lift, accuracy: 0.002, "The gap is measured across the slope, frame \(frame).")
            XCTAssertGreaterThan(simd_dot(simd_normalize(world.transformDirection([0, 1, 0])), slope), cos(1.5 * .pi / 180), "frame \(frame)")
        }
    }

    /// The same for the leg of a character: the ankle reaches for a goal that stays on the ground.
    func testTheFootOfACharacterStaysOnUnevenGround() throws {
        var h = HeroScene()
        var s = Stage(doc: h.doc)
        let block = s.add("Step", Transform(translation: [1.2, 0.35, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 12)), mesh: .cube(size: [3, 0.4, 3]))
        let goal = s.add("Foot Goal", Transform(translation: [1, 0, 0]), rules: [Self.rule(.surface(.init(gap: 0.1), on: block))])
        s.doc.skeletons[h.rig.id]?.ikConstraints = [IKConstraint(name: "Leg", endEffectorJointID: h.hand, chainLength: 2, targetObjectID: goal)]
        s.move(.objectTranslation(goal), [(0, .vec3([0.6, 0, 0])), (48, .vec3([1.2, 0, 0.5]))])
        for frame in [0, 20, 48] {
            let packet = s.packet(frame), place = try s.place(goal, frame)
            let top = 0.35 + (place.x - 1.2) * tan(12 * .pi / 180) + 0.2 / cos(12 * .pi / 180)
            XCTAssertEqual(place.y, top + 0.1, accuracy: 1e-6)
            let ankle = try XCTUnwrap(packet.skeletons.first { $0.id == h.rig.id }?.jointWorldMatrices[h.hand]).transformPoint(.zero)
            XCTAssertLessThan(simd_distance(ankle, place), 0.01, "The leg reaches it at frame \(frame).")
        }
        h.doc = s.doc
        XCTAssertFalse(h.packet().hasBlockingErrors)
    }

    /// Only the wheel has keys. The rod aims at the pin, and the piston slides in a cylinder that leans.
    func testAPistonFollowsItsWheel() throws {
        var s = Stage()
        let engine = s.add("Engine", Transform(translation: [3, 1, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 25)))
        let wheel = s.add("Wheel", parent: engine), pin = s.add("Pin", Transform(translation: [0.5, 0, 0]), parent: wheel)
        let piston = s.add("Piston", Transform(translation: [0, 2, 0]), parent: engine, rules: [Self.rule(.distance(.init(length: 2, slide: .y), to: pin))])
        s.move(.objectRotation(wheel), (0...4).map { ($0 * 12, .quat(Quatd(axis: [0, 0, 1], angleDegrees: Double($0) * 90))) })
        let cylinder = Transform(translation: [3, 1, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 25)).matrix
        for frame in 0...48 {
            let angle = Double(frame) / 48 * 2 * .pi, high = 0.5 * sin(angle) + (4 - pow(0.5 * cos(angle), 2)).squareRoot()
            assertClose(try s.place(piston, frame), cylinder.transformPoint([0, high, 0]), 1e-9, "frame \(frame)")
        }
        XCTAssertNil(s.doc.clips.values.first?.tracks.first { $0.target.objectID == piston })
    }

    func testALidOpensItsLatch() throws {
        var s = Stage()
        let chest = s.add("Chest", Transform(translation: [0, 0, 5], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 90)))
        let lid = s.add("Lid", Transform(translation: [0, 1, -0.5]), parent: chest)
        let link = LinkedMovement(source: .init(.turn, .x, from: 0, to: -60), result: .init(.turn, .z, from: 0, to: 45))
        let latch = s.add("Latch", Transform(translation: [0, 0.8, 0.5], scale: [1, 2, 1]), parent: chest, rules: [Self.rule(.move(link, with: lid))])
        s.move(.objectRotation(lid), [(0, .quat(.identity)), (24, .quat(Quatd(axis: [1, 0, 0], angleDegrees: -60))), (48, .quat(Quatd(axis: [1, 0, 0], angleDegrees: -100)))])
        for (frame, degrees) in [(0, 0.0), (12, 22.5), (24, 45), (48, 45)] {
            let wanted = s.doc.objects[chest]!.transform.matrix * Transform(translation: [0, 0.8, 0.5], rotation: Quatd(axis: [0, 0, 1], angleDegrees: degrees), scale: [1, 2, 1]).matrix
            assertSamePlace(try s.world(latch, frame), wanted, 1e-6, "frame \(frame)")
        }
    }

    // MARK: - Two distances

    private func rods(_ far: Double) -> (Stage, ObjectID) {
        var s = Stage()
        let a = s.add("Left", Transform(translation: [-2, 0, 0])), b = s.add("Right")
        let load = s.add("Load", Transform(translation: [0.3, -1, 0]), rules: [Self.rule(.distance(.init(length: 2.5), to: a)), Self.rule(.distance(.init(length: 2.5), to: b))])
        s.move(.objectTranslation(b), [(0, .vec3([2, 0, 0])), (24, .vec3([far, 0, 0])), (48, .vec3([2, 0, 0]))])
        return (s, load)
    }

    /// Played forward, played backward and jumped to, two rods give the same place, also while they cannot both be right.
    func testTwoRodsGiveTheSamePlaceHoweverAFrameIsReached() throws {
        for far in [2.5, 6] {
            let (s, load) = rods(far), forward = SceneEvaluator(), backward = SceneEvaluator()
            let played = try (0...48).map { try s.place(load, $0, forward) }
            for frame in (0...48).reversed() { XCTAssertEqual(try s.place(load, frame, backward), played[frame], "frame \(frame)") }
            for frame in [31, 7, 24, 48, 0, 13] { XCTAssertEqual(try s.place(load, frame), played[frame], "frame \(frame)") }
        }
    }

    func testRodsThatDisagreeSayItAndDoNotTremble() throws {
        let (s, load) = rods(6), evaluator = SceneEvaluator()
        func notes(_ frame: Int) -> [DiagnosticItem] { s.packet(frame, evaluator).diagnostics.filter { $0.code == ObjectRuleEvaluation.conflictCode } }
        XCTAssertTrue(notes(0).isEmpty)
        let note = try XCTUnwrap(notes(24).first)
        XCTAssertEqual(notes(24).count, 1)
        XCTAssertTrue(note.message.contains("‘Load’ cannot all be right here"), note.message)
        XCTAssertEqual(note.targetEntity, load.uuidString)
        XCTAssertEqual(notes(24), [note], "A frame that is reused says it as well.")
        // At frame 24 the targets are 8 m apart, and each rod is 1.5 m too short.
        assertClose(try s.place(load, 24), [2, 0, 0], 1e-6)
        // While the rods are pulled apart, the load moves half as far as the target, frame by frame.
        for frame in 10..<23 { assertClose(try s.place(load, frame + 1) - s.place(load, frame), [0.5 * 4 / 24, 0, 0], 1e-6, "frame \(frame)") }
    }

    // MARK: - The other rules

    func testStandingInAHouseAndOnALevelFloor() throws {
        var s = Stage()
        // Two floors, 2.8 m apart. Someone on the lower one passes by the upper one, and without headroom the highest counts.
        let floors = s.add("Floors", mesh: .cube(size: [6, 0.2, 6]))
        s.modify(floors, [ModifierSpec(kind: .array(count: 2, offset: [0, 2.8, 0], rotationDegrees: .zero, scale: .one))])
        let guest = s.add("Guest", Transform(translation: [0, 0.3, 0]), rules: [Self.rule(.surface(.init(headroom: 1), on: floors))])
        XCTAssertEqual(try s.place(guest).y, 0.1, accuracy: 1e-9)
        s.doc.objects[guest]?.constraints = [Self.rule(.surface(.init(), on: floors))]
        XCTAssertEqual(try s.place(guest).y, 2.9, accuracy: 1e-9)
        let roof = MeshHandle.cube(size: [6, 0.2, 6]), house = s.add("House", Transform(translation: [0, 3, 0]), mesh: roof)
        let person = s.add("Person", Transform(translation: [0, 0.4, 0]), rules: [Self.rule(.surface(.init(headroom: 1), on: house))])
        XCTAssertEqual(try s.place(person).y, 3.1, accuracy: 1e-9, "Nothing else is there to stand on.")
        s.doc.objects[person]?.transform.translation.y = 3.05
        XCTAssertEqual(try s.place(person).y, 3.1, accuracy: 1e-9, "Inside something solid, its top counts.")
        let box = s.add("Ball", Transform(translation: [9, -4, 0]), rules: [Self.rule(.surface(.init(way: .neverThrough, gap: 0.5, level: 1), on: nil))])
        XCTAssertEqual(try s.place(box), [9, 1.5, 0])
        s.doc.objects[box]?.transform.translation.y = 4
        XCTAssertEqual(try s.place(box), [9, 4, 0])
        s.doc.objects[person]?.transform.translation = [50, 0.4, 0]
        XCTAssertEqual(try s.place(person), [50, 0.4, 0], "Beside the ground it keeps its height.")
        XCTAssertTrue(s.packet().diagnostics.contains { $0.code == ObjectRuleEvaluation.groundCode })
    }

    // MARK: - The gap

    /// The lowest point of a box above a ground, seen from every corner.
    private func clearance(_ world: simd_double4x4, _ size: SIMD3<Double>, above ground: (SIMD3<Double>) -> Double) -> Double {
        (0..<8).map { i in
            let p = world.transformPoint(size / 2 * SIMD3(i & 1 == 0 ? -1 : 1, i & 2 == 0 ? -1 : 1, i & 4 == 0 ? -1 : 1))
            return p.y - ground(p)
        }.min()!
    }

    /// 0 touches, wherever the pivot is and however the object is turned, stretched or carried.
    func testAGapOfZeroTouches() throws {
        var s = Stage()
        let size = SIMD3(0.4, 0.4, 0.4), box = MeshHandle.cube(size: size)
        let ground = s.add("Ground", mesh: .cube(size: [6, 0.2, 6]))
        let crate = s.add("Crate", Transform(translation: [0.6, 1.6, 0]), mesh: box, rules: [Self.rule(.surface(.init(), on: ground))])
        XCTAssertEqual(try s.place(crate).y, 0.3, accuracy: 1e-9)
        s.doc.objects[crate]?.constraints = [Self.rule(.surface(.init(gap: 0.25), on: ground))]
        XCTAssertEqual(try s.place(crate).y, 0.55, accuracy: 1e-9)
        let cart = s.add("Cart", Transform(translation: [0, 2, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: 25), scale: [1, 2, 0.5]))
        for parent in [nil, cart] {
            for turn in [Quatd.identity, Quatd(axis: [0, 0, 1], angleDegrees: 45), Quatd(axis: simd_normalize([1, 2, 3]), angleDegrees: 70)] {
                for target in [ground, nil] {
                    s.doc.objects[crate]?.parentID = parent
                    s.doc.objects[crate]?.transform = Transform(translation: [0.3, 1, 0.2], rotation: turn, scale: [1, -1.5, 2])
                    s.doc.objects[crate]?.constraints = [Self.rule(.surface(.init(level: 0.1), on: target))]
                    XCTAssertEqual(clearance(try s.world(crate), size) { _ in 0.1 }, 0, accuracy: 1e-9)
                }
            }
        }
        // Its own feet are the pivot already.
        let lifted = try XCTUnwrap(box.deformed(to: box.vertices.map { SIMD3($0.position.x, $0.position.y + 0.2, $0.position.z) }))
        let vase = s.add("Vase", mesh: lifted, rules: [Self.rule(.surface(.init(), on: ground))])
        XCTAssertEqual(try s.place(vase).y, 0.1, accuracy: 1e-9)
        s.modify(vase, [ModifierSpec(kind: .array(count: 2, offset: [0, -0.5, 0], rotationDegrees: .zero, scale: .one))])
        XCTAssertEqual(try s.place(vase).y, 0.6, accuracy: 1e-9, "The copy below it counts as well.")
    }

    /// On a slope nothing sinks in, whether the object leans or stays upright.
    func testNothingSinksIntoASlope() throws {
        var s = Stage()
        let size = SIMD3(0.4, 0.4, 0.4), tilt = tan(20 * Double.pi / 180), top = { (p: SIMD3<Double>) in p.x * tilt + 0.1 / cos(20 * .pi / 180) }
        let slope = s.add("Slope", Transform(rotation: Quatd(axis: [0, 0, 1], angleDegrees: 20)), mesh: .cube(size: [8, 0.2, 8]))
        for leans in [true, false] {
            let crate = s.add("Crate", Transform(translation: [0.6, 3, 0], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 30)), mesh: .cube(size: size),
                              rules: [Self.rule(.surface(.init(leans: leans, width: 0.4), on: slope))])
            let world = try s.world(crate)
            XCTAssertEqual(clearance(world, size, above: top), 0, accuracy: 1e-9, "leans: \(leans)")
            XCTAssertEqual(world.transformPoint(.zero).x, 0.6, accuracy: 1e-12)
            s.doc.objects[crate]?.constraints = [Self.rule(.surface(.init(gap: 0.1, leans: leans, width: 0.4), on: slope))]
            XCTAssertEqual(clearance(try s.world(crate), size, above: top), leans ? 0.1 / cos(20 * .pi / 180) : 0.1, accuracy: 1e-9)
            // What leans stands on its whole underside.
            let low = [SIMD3(-0.2, -0.2, -0.2), [0.2, -0.2, -0.2], [-0.2, -0.2, 0.2], [0.2, -0.2, 0.2]].map { p in let q = world.transformPoint(p); return q.y - top(q) }
            XCTAssertEqual(low.max()! < 1e-9, leans)
        }
    }

    /// A change of the shape moves the object at once, also when frames are reused.
    func testTheGapFollowsAChangedShape() throws {
        var s = Stage()
        let post = s.add("Post", mesh: .cube(size: [1, 1, 1]), rules: [Self.rule(.surface(.init(), on: nil))]), evaluator = SceneEvaluator()
        XCTAssertEqual(try s.place(post, 0, evaluator).y, 0.5, accuracy: 1e-9)
        let id = try XCTUnwrap(s.doc.objects[post]?.kind.meshData?.meshID)
        s.doc.meshes[id] = .cube(size: [1, 3, 1])
        s.doc.revision += 1
        XCTAssertEqual(try s.place(post, 0, evaluator).y, 1.5, accuracy: 1e-9)
    }

    /// Riding counts from the floor, so an object that touches the floor touches the ground.
    func testRidingKeepsTheSpaceUnderTheObject() throws {
        var s = Stage()
        let ground = s.add("Ground", Transform(translation: [0, 0.9, 0]), mesh: .cube(size: [6, 0.2, 6]))
        let crate = s.add("Crate", Transform(translation: [0, 0.2, 0]), mesh: .cube(size: [0.4, 0.4, 0.4]), rules: [Self.rule(.surface(.init(way: .ride), on: ground))])
        XCTAssertEqual(try s.place(crate).y, 1.2, accuracy: 1e-9)
        s.doc.objects[crate]?.transform.translation.y = 0.5
        XCTAssertEqual(try s.place(crate).y, 1.5, accuracy: 1e-9)
        s.doc.objects[crate]?.constraints = [Self.rule(.surface(.init(way: .neverThrough), on: ground))]
        XCTAssertEqual(try s.place(crate).y, 1.2, accuracy: 1e-9)
        s.doc.objects[crate]?.transform.translation.y = 1.3
        XCTAssertEqual(try s.place(crate).y, 1.3, accuracy: 1e-9)
    }

    /// The boxes only save time. Every direction finds the same point as a search through all of them.
    func testTheUndersideOfAHeavyShapeIsExact() throws {
        let cloud = (0..<5000).map { i -> SIMD3<Double> in
            let a = Double(i) * 2.399963, h = 1 - 2 * (Double(i) + 0.5) / 5000, r = (1 - h * h).squareRoot()
            return SIMD3(cos(a) * r * 2, h + 0.3 * sin(a * 7), sin(a) * r) * (1 + 0.2 * sin(Double(i)))
        }
        let shape = try XCTUnwrap(Underside(cloud))
        for i in 0..<60 {
            let world = Transform(translation: [5, 6, 7], rotation: Quatd(axis: simd_normalize([1, Double(i % 7) - 3, Double(i % 5) - 2]), angleDegrees: Double(i) * 23), scale: [1, i % 2 == 0 ? 1 : -2, 0.7]).matrix
            let up = simd_normalize(SIMD3(sin(Double(i)), 1.2, cos(Double(i)))), pivot = world.transformPoint(.zero)
            XCTAssertEqual(shape.depth(world, up: up), -cloud.map { simd_dot(world.transformPoint($0) - pivot, up) }.min()!, accuracy: 1e-9)
        }
    }

    func testUndersideAfterTurningAndFlippingAWideShape() throws {
        let edge: [SIMD3<Double>] = [[-1000, -2, 3], [1000, -2, 7], [0, 5, -1]]
        for cloud in [edge, edge + Array(repeating: SIMD3<Double>.zero, count: 300)] {
            let shape = try XCTUnwrap(Underside(cloud))
            for scaleY in [2.0, -3.0] {
                let world = Transform(translation: [4, 1, -5], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 37), scale: [3, scaleY, 0.5]).matrix
                let pivot = world.transformPoint(.zero)
                for up: SIMD3<Double> in [[0, 1, 0], [1e-10, 1, 0], [0, 1, -1e-10]] {
                    let expected = cloud.map { simd_dot(world.transformPoint($0) - pivot, up) }.min()!
                    XCTAssertEqual(shape.depth(world, up: up), -expected, accuracy: 1e-10)
                }
            }
        }
    }

    func testStandingOnTopOfAScaledShelf() throws {
        var s = Stage()
        let building = s.add("Shelf", Transform(translation: [0, 1, 0], rotation: .identity), mesh: .cube(size: [4, 2, 4]))
        let cup = s.add("Cup", Transform(translation: [0, 2.3, 0]), rules: [Self.rule(.surface(.init(headroom: 0.5), on: building))])
        XCTAssertEqual(try s.place(cup).y, 2, accuracy: 1e-9)
        s.doc.objects[building]?.transform.scale = [1, 1.5, 1]
        XCTAssertEqual(try s.place(cup).y, 2.5, accuracy: 1e-9, "The ground was scaled.")
    }

    func testTheGroundIsReadWithItsOwnModifiers() throws {
        var s = Stage()
        let ground = s.add("Ground", mesh: .cube(size: [2, 1, 2]))
        s.modify(ground, [ModifierSpec(kind: .array(count: 2, offset: [0, 1, 0], rotationDegrees: .zero, scale: .one))])
        let cup = s.add("Cup", rules: [Self.rule(.surface(.init(), on: ground))])
        XCTAssertEqual(try s.place(cup).y, 1.5, accuracy: 1e-6)
    }

    func testMatchingAndMixing() throws {
        var s = Stage()
        let place = Transform(translation: [1, 2, 3], rotation: .fromEulerXYZDegrees([10, 50, -30]), scale: [2, 3, -1])
        let a = s.add("A", place), b = s.add("B", Transform(translation: [5, 2, 3]))
        let twin = s.add("Twin", rules: [Self.rule(.match(a))])
        assertSamePlace(try s.world(twin), place.matrix)
        // A mix leaves the object where it is, and goes half the way when one of two moves.
        func member(_ id: ObjectID, _ share: Double) throws -> MixMember { MixMember(id, share: share, offset: try ChildOfInverse(targetWorld: s.doc.objects[id]!.transform.matrix)) }
        let own = Transform(translation: [3, 0, 0], rotation: .fromEulerXYZDegrees([0, 20, 0]))
        let mixed = s.add("Mixed", own, rules: [Self.rule(.mix([try member(a, 1), try member(b, 1)]))])
        assertSamePlace(try s.world(mixed), own.matrix, 1e-9, "Nothing jumps.")
        s.doc.objects[b]?.transform.translation += [0, 2, 0]
        assertClose(try s.place(mixed), [3, 1, 0], 1e-9)
    }

    func testSizeLimitsAndSettingsThatMakeNoSense() throws {
        var s = Stage()
        let box = s.add("Box", Transform(translation: [1, 0, 0], scale: [0.1, 5, 1]), rules: [Self.rule(.limitScale(smallest: [0.5, 0.5, 0.5], largest: [2, 2, 2]))])
        let world = try s.world(box)
        XCTAssertEqual(simd_length(world.transformDirection([1, 0, 0])), 0.5, accuracy: 1e-9)
        XCTAssertEqual(simd_length(world.transformDirection([0, 1, 0])), 2, accuracy: 1e-9)
        XCTAssertThrowsError(try s.apply(.addConstraint(objectID: box, constraint: Self.rule(.limitScale(smallest: [3, 3, 3], largest: [1, 1, 1])))))
        XCTAssertThrowsError(try s.apply(.addConstraint(objectID: box, constraint: Self.rule(.distance(.init(length: -1), to: nil)))))
    }

    /// Taking hold and letting go on cue is as smooth as the keys are.
    func testStrengthCanHaveKeys() throws {
        var s = Stage()
        let ground = s.add("Hills", mesh: try Self.hills()), hold = Self.rule(.surface(.init(), on: ground))
        let foot = s.add("Foot", Transform(translation: [1, 4, 1]), rules: [hold])
        s.move(.objectTranslation(foot), [(0, .vec3([1, 4, 1])), (48, .vec3([1, 4, 1]))])
        let clip = try XCTUnwrap(s.doc.clips.values.first)
        s.doc.propertyAnimation = PropertyAnimation(curves: [PropertyCurve(clipID: clip.id, target: AnimatedPath(foot.rawValue, .constraintInfluence, element: hold.id),
            keys: [Keyframe(tick: clip.tick(atFrame: 0), value: .scalar(0), interpolation: .linear), Keyframe(tick: clip.tick(atFrame: 40), value: .scalar(1), interpolation: .linear)])])
        let low = Self.hill(1, 1)
        for frame in 0...48 { XCTAssertEqual(try s.place(foot, frame).y, 4 + (low - 4) * min(1, Double(frame) / 40), accuracy: 0.002, "frame \(frame)") }
    }

    /// Orbit Around was the last rule that could not circle a bone.
    func testCirclingABone() throws {
        var h = HeroScene()
        h.pose(h.arm, [10, 35, 60])
        let kind = ObjectConstraintKind.orbitAround(targetObjectID: nil, radius: 0.5, speedDegreesPerSecond: 0, axis: .y, phaseDegrees: 0)
        try h.apply(.addConstraint(objectID: h.sword, constraint: ObjectConstraint(kind: kind).following(h.link(h.hand))))
        let hand = try h.skin(h.hand) * XCTUnwrap(h.rig.joints.last).inverseBindMatrix.inverse
        assertClose(try h.world(h.sword).transformPoint(.zero), hand.transformPoint(.zero) + [0.5, 0, 0])
    }

    /// An elbow that bends moves something else.
    func testABoneDrivesAnotherMovement() throws {
        var h = HeroScene()
        let rule = LinkedMovement(source: .init(.turn, .x, from: 0, to: 90), result: .init(.move, .y, from: 0, to: 1))
        try h.apply(.addConstraint(objectID: h.sword, constraint: Self.rule(.move(rule, with: nil), bone: h.link(h.arm))))
        h.doc.objects[h.hero]?.transform = Transform(translation: [4, 0, 0], rotation: .fromEulerXYZDegrees([0, 80, 0]))
        for degrees in [0.0, 45, 90] {
            h.pose(h.arm, [degrees, 0, 0])
            XCTAssertEqual(try h.world(h.sword).transformPoint(.zero).y, degrees / 90, accuracy: 1e-9)
        }
    }

    // MARK: - Circles, deleting, copying and pasting

    func testACircleIsRefusedWhenItIsMade() throws {
        var s = Stage()
        let a = s.add("Cart"), b = s.add("Horse")
        try s.apply(.addConstraint(objectID: a, constraint: Self.rule(.distance(.init(length: 1), to: b))))
        XCTAssertThrowsError(try s.apply(.addConstraint(objectID: b, constraint: Self.rule(.match(a))))) {
            XCTAssertTrue("\($0)".contains("Cart") && "\($0)".contains("Horse") && "\($0)".contains("Nothing can go first"), "\($0)")
        }
        XCTAssertThrowsError(try s.apply(.addConstraint(objectID: a, constraint: Self.rule(.match(a)))), "It cannot follow itself.")
    }

    private func followers(_ h: inout HeroScene) throws -> (rod: ObjectConstraint, mix: ObjectConstraint, other: ObjectID) {
        let other = SceneObject(name: "Post", collectionID: h.doc.rootCollectionID, transform: Transform(translation: [0, 0, 6]), kind: .empty)
        try h.apply(.addObject(object: other, mesh: nil))
        let hand = try h.link(h.hand), rod = Self.rule(.distance(.init(length: 1), to: nil), bone: hand)
        let mix = Self.rule(.mix([MixMember(hand), MixMember(try h.link(h.arm)), MixMember(other.id)]))
        for rule in [rod, mix] { try h.apply(.addConstraint(objectID: h.sword, constraint: rule)) }
        return (rod, mix, other.id)
    }

    func testDeletingTheCharacter() throws {
        var h = HeroScene()
        let made = try followers(&h)
        let command = BoneAttachmentMotion.releasing(.deleteObjects(objectIDs: [h.hero], keepChildren: false), in: h.doc, at: h.still)
        try h.apply(command)
        let left = try XCTUnwrap(h.doc.objects[h.sword]?.constraints)
        XCTAssertEqual(left.map(\.id), [made.mix.id], "The rod goes. The mix keeps the post.")
        XCTAssertEqual(left.first?.kind.rule?.members.map(\.objectID), [made.other])
        XCTAssertFalse(h.packet().hasBlockingErrors)
        try h.apply(.deleteObjects(objectIDs: [made.other], keepChildren: false))
        XCTAssertEqual(h.doc.objects[h.sword]?.constraints, [], "With its last part, the mix goes too.")
    }

    func testDeletingABone() throws {
        var h = HeroScene()
        let made = try followers(&h)
        var rig = try XCTUnwrap(h.doc.skeletons[h.rig.id])
        rig.joints.removeAll { $0.id == h.hand }
        guard case .batch(let commands, _) = BoneAttachmentMotion.releasing(.updateSkeleton(skeleton: rig), in: h.doc, at: h.still), let first = commands.first else { return XCTFail("The rules have to go first.") }
        try h.apply(first)
        let left = try XCTUnwrap(h.doc.objects[h.sword]?.constraints)
        XCTAssertEqual(left.map(\.id), [made.mix.id])
        XCTAssertEqual(left.first?.links.map(\.jointID), [h.arm])
    }

    /// Follows the copy, and its place on the copy is the one it had on the original.
    private func check(_ scene: DocumentSnapshot, _ copy: ObjectID, hero: ObjectID, _ h: HeroScene, line: UInt = #line) throws {
        let rules = try XCTUnwrap(scene.objects[copy]?.constraints, line: line)
        XCTAssertEqual(rules.count, 2, line: line)
        XCTAssertFalse(rules.flatMap(\.links).isEmpty, line: line)
        for link in rules.flatMap(\.links) {
            XCTAssertEqual(link.characterID, hero, line: line)
            XCTAssertEqual(scene.objects[hero]?.kind.meshData?.skinBinding?.skeletonID, link.skeletonID, line: line)
            XCTAssertNotNil(scene.bone(link), line: line)
        }
        XCTAssertFalse(SceneEvaluator().evaluate(snapshot: scene, frame: 0).hasBlockingErrors, line: line)
    }

    func testDuplicatingTheCharacterWithItsFollower() throws {
        var h = HeroScene()
        _ = try followers(&h)
        let known = Set(h.doc.objects.keys)
        try h.apply(.duplicateObjects(objectIDs: [h.hero, h.sword], linked: false, offset: [3, 0, 0]))
        let new = h.doc.objects.values.filter { !known.contains($0.id) }
        let hero = try XCTUnwrap(new.first { $0.kind.meshData?.skinBinding != nil }), sword = try XCTUnwrap(new.first { !$0.constraints.isEmpty })
        XCTAssertNotEqual(hero.id, h.hero)
        try check(h.doc, sword.id, hero: hero.id, h)
        XCTAssertTrue(h.doc.objects[h.sword]!.constraints.flatMap(\.links).allSatisfy { $0.characterID == h.hero }, "The original stays as it was.")
    }

    func testPastingTheCharacterWithItsFollower() throws {
        var h = HeroScene()
        let made = try followers(&h)
        // The stage files its meshes under other names than their own, which a second project refuses.
        for id in h.doc.objects.keys {
            guard var data = h.doc.objects[id]?.kind.meshData, let mesh = h.doc.meshes[data.meshID] else { continue }
            h.doc.meshes[mesh.meshID] = mesh
            data.meshID = mesh.meshID
            h.doc.objects[id]?.kind = .mesh(data)
        }
        let clip = try BoneAttachmentMotion.copy([h.hero, h.sword, made.other], in: h.doc, at: h.still)
        for target in [h.doc, .makeEmpty()] {
            let known = Set(target.objects.keys), paste = try target.paste(clip)
            let scene = try DocumentReducer.apply(command: paste.command, to: target, selection: SelectionState(), nextRevision: target.revision + 1).get().snapshot
            let new = scene.objects.values.filter { !known.contains($0.id) }
            let hero = try XCTUnwrap(new.first { $0.kind.meshData?.skinBinding != nil }), sword = try XCTUnwrap(new.first { !$0.constraints.isEmpty })
            try check(scene, sword.id, hero: hero.id, h)
        }
        // Without the character, elsewhere, nothing is left to follow but the post.
        let alone = try BoneAttachmentMotion.copy([h.sword], in: h.doc, at: h.still), empty = DocumentSnapshot.makeEmpty(), paste = try empty.paste(alone)
        let scene = try DocumentReducer.apply(command: paste.command, to: empty, selection: SelectionState(), nextRevision: 1).get().snapshot
        XCTAssertFalse(SceneEvaluator().evaluate(snapshot: scene, frame: 0).hasBlockingErrors)
        XCTAssertTrue(scene.objects.values.flatMap(\.constraints).flatMap(\.links).isEmpty)
    }

    // MARK: - Cost

    /// Physics and recordings leave out meshes that they do not need. The ground is needed, or a post would sink and cut its hole elsewhere.
    func testPhysicsAndRecordingsKeepTheGround() throws {
        var s = Stage()
        let ground = s.add("Ground", mesh: .cube(size: [6, 2, 6]))
        let post = s.add("Post", Transform(translation: [0.3, 0, 0]), mesh: .cube(size: [0.4, 0.4, 0.4]), rules: [Self.rule(.surface(.init(), on: ground))])
        let wall = s.add("Wall", Transform(translation: [0, 1.5, 0]), mesh: .cube(size: [2, 1, 1]))
        s.modify(wall, [ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: post))])
        s.doc.objects[wall]?.physics = ObjectPhysics(kind: .obstacle, shape: .mesh)
        s.doc.physics = ScenePhysics(world: .init(endFrame: 24))
        let full = try XCTUnwrap(shape(of: wall, in: s.doc)), plain = MeshHandle.cube(size: [2, 1, 1])
        XCTAssertGreaterThan(full.vertices.count, plain.vertices.count, "The post must cut something, or this test shows nothing.")
        let kept = try XCTUnwrap(PhysicsShapeReader.evaluated([wall], in: s.doc, clipID: nil, tick: 0)[wall])
        XCTAssertEqual(PhysicsSetup.geometryDigest(kept), PhysicsSetup.geometryDigest(full))

        // The leg of a character reaches for a foot on the same ground while its skin is recorded.
        var h = HeroScene()
        var t = Stage(doc: h.doc)
        let block = t.add("Step", Transform(translation: [1.2, 0.35, 0]), mesh: .cube(size: [3, 0.4, 3]))
        let goal = t.add("Foot Goal", Transform(translation: [1, 0, 0]), rules: [Self.rule(.surface(.init(gap: 0.1), on: block))])
        t.doc.skeletons[h.rig.id]?.ikConstraints = [IKConstraint(name: "Leg", endEffectorJointID: h.hand, chainLength: 2, targetObjectID: goal)]
        t.move(.objectTranslation(goal), [(0, .vec3([0.6, 0, 0])), (48, .vec3([1.2, 0, 0.5]))])
        h.doc = t.doc
        let scene = try MotionRecording(h.doc, objectID: h.hero, frames: 0...2)
        try scene.forEachFrame { frame, points in
            let mesh = try XCTUnwrap(self.shape(of: h.hero, in: h.doc, frame))
            let shown = withExtendedLifetime(mesh) { Array(mesh.vertices) }
            XCTAssertEqual(points.count, shown.count)
            for (a, b) in zip(points, shown) { XCTAssertLessThan(simd_distance(a, SIMD3(b.position.x, b.position.y, b.position.z)), 1e-9, "frame \(frame)") }
        }
    }

    private func shape(of id: ObjectID, in doc: DocumentSnapshot, _ frame: Int = 0) -> MeshHandle? {
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: doc.renderSettings.activeClipID, frame: frame, quality: .full)
        return packet.instances.first { $0.objectID == id }.flatMap { packet.meshes[$0.contentKey]?.meshHandle }
    }

    /// A finished run is out of date once the ground under something in it, or the thing's own underside, has another shape.
    func testAPhysicsRunNoticesAChangedGround() throws {
        var s = Stage()
        let ground = s.add("Ground", mesh: .cube(size: [6, 2, 6]))
        let post = s.add("Post", mesh: .cube(size: [0.4, 0.4, 0.4]), rules: [Self.rule(.surface(.init(), on: ground))])
        s.doc.objects[post]?.physics = ObjectPhysics(kind: .obstacle)
        s.doc.objects[s.add("Ball", Transform(translation: [0, 5, 0]), mesh: .cube(size: .one))]?.physics = ObjectPhysics(kind: .rigid)
        s.doc.physics = ScenePhysics(world: .init(endFrame: 24))
        let digest = { (doc: DocumentSnapshot) in try PhysicsSetup(doc, sourceClipID: nil).digest() }
        let first = try digest(s.doc)
        XCTAssertEqual(try digest(s.doc), first)
        let other = s.add("Elsewhere", mesh: .cube(size: .one))
        XCTAssertEqual(try digest(s.doc), first, "Nothing stands on it.")

        var taller = s.doc
        taller.meshes[try XCTUnwrap(taller.objects[ground]?.kind.meshData?.meshID)] = .cube(size: [6, 3, 6])
        XCTAssertNotEqual(try digest(taller), first)
        var bent = s
        bent.modify(ground, [ModifierSpec(kind: .array(count: 2, offset: [0, 1, 0], rotationDegrees: .zero, scale: .one))])
        XCTAssertNotEqual(try digest(bent.doc), first)
        var moved = s.doc
        moved.objects[ground]?.transform.translation.y = 1
        XCTAssertNotEqual(try digest(moved), first)
        var elsewhere = s.doc
        elsewhere.objects[other]?.transform.translation.y = 1
        XCTAssertEqual(try digest(elsewhere), first)
    }

    func testObjectsDoNotGrow() {
        // The first number was measured in the version before there were rules. The second is the limit for every feature together.
        XCTAssertEqual(MemoryLayout<ObjectConstraintKind>.size, 82, "Other constraints stay as small as they were.")
        XCTAssertLessThanOrEqual(MemoryLayout<SceneObject>.size, 432, "So do objects.")
    }

    /// Twenty objects on 100,000 triangles. The ground is prepared once, also when it moves as a whole.
    func testTwentyObjectsOnABigGroundAreQuick() throws {
        var s = Stage()
        let ground = s.add("Hills", mesh: try Self.hills(224))
        XCTAssertGreaterThan(ModifierStackEvaluator.derivedTriangleCount(of: s.doc.meshes.values.first!), 100_000)
        // Each of them has a shape of its own to stand on.
        let flat = MeshHandle.plane(width: 1, depth: 1, segX: 40, segZ: 40)
        let walker = try XCTUnwrap(flat.deformed(to: flat.vertices.map { SIMD3($0.position.x, 0.3 * pow($0.position.x, 2) - 0.2 * sin($0.position.z * 4), $0.position.z) }))
        for i in 0..<20 {
            let id = s.add("Walker \(i)", mesh: walker, rules: [Self.rule(.surface(.init(gap: 0.01, leans: true), on: ground))]), z = Double(i) * 0.8 - 8
            s.move(.objectTranslation(id), [(0, .vec3([-8, 0, z])), (48, .vec3([8, 0, z]))])
        }
        let clip = s.doc.clips.values.first!
        // All of the work is on this thread. Its processor time leaves out the wait for other programs on a busy Mac.
        func spent() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6 }
        func frame(_ frame: Int, _ doc: DocumentSnapshot, _ previous: TransformPlan?) throws -> (TransformPlan, spent: Double, watch: Double) {
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: clip.id, frame: frame).pose, start = ContinuousClock.now, before = spent()
            let plan = try ConstraintEvaluator.resolve(snapshot: doc, pose: pose, previous: previous)
            return (plan, spent() - before, Double((ContinuousClock.now - start).components.attoseconds) / 1e15)
        }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        var (plan, first, _) = try frame(0, s.doc, TransformPlan(documentID: s.doc.documentID)), rounds = [Double](), watches = [Double](), moves = [Double]()
        // Five rounds, and the one in the middle counts.
        for round in 1...5 {
            var times = [Double]()
            for i in 1...48 {
                let next = try frame(i, s.doc, plan)
                plan = next.0
                times.append(next.spent)
                watches.append(next.watch)
            }
            rounds.append(median(times))
            s.doc.objects[ground]?.transform.translation.y = Double(round)
            let moved = try frame(48, s.doc, plan)
            plan = moved.0
            moves.append(moved.spent)
        }
        print("GROUND first \(first) ms, rounds \(rounds) ms, on the clock \(median(watches)) ms, after moving the ground \(moves) ms")
        XCTAssertLessThan(median(rounds), 2)
        XCTAssertLessThan(median(moves), max(2, first / 2), "Moving the ground prepares nothing again.")
    }
}
