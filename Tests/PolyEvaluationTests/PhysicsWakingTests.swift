import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// Which force fields wake a body that waits for a touch. What friction holds and what counts as rest decide it.
final class PhysicsWakingTests: XCTestCase {
    private let step = 1.0 / 192

    /// A body that waits on the floor, or in mid air.
    private func waiting(_ half: SIMD3<Double> = [0.5, 0.5, 0.5], friction: Double = 0.5, height: Double? = nil, gravity: SIMD3<Double> = RigidWorld.earth) throws -> RigidWorld {
        try RigidWorld.test([(.test(.box(half), friction: friction, asleep: true), .at(0, height ?? half.y)), (.test(.floor, mass: 0, friction: friction), .at(0, 0))], gravity: gravity)
    }

    private func wakes(_ world: RigidWorld, _ push: SIMD3<Double>) -> Bool {
        var world = world
        world.feel { _ in (air: .zero, push: push) }
        return !world.states[0].isAsleep
    }

    func testFrictionAndTheLimitOfRestDecide() throws {
        XCTAssertEqual(RigidWorld.leastPull, RigidWorld.sleepSpeed / RigidWorld.sleepDelay)
        for friction in [0.2, 0.5, 0.9] {
            let world = try waiting(friction: friction), limit = friction * 9.81 + RigidWorld.leastPull
            XCTAssertFalse(wakes(world, [limit - 0.001, 0, 0]), "\(friction)")
            XCTAssertTrue(wakes(world, [0, 0, limit + 0.001]), "\(friction)")
        }
        // Pressed down it holds better, and pulled up it holds worse.
        XCTAssertFalse(wakes(try waiting(), [6, -4, 0]))
        XCTAssertTrue(wakes(try waiting(), [4, 4, 0]))
        XCTAssertFalse(wakes(try waiting(), [0, 9.8, 0]))
        XCTAssertTrue(wakes(try waiting(), [0, 10, 0]))
        // Nothing holds it in space, so that only the limit of rest is left. No force at all never wakes anything.
        let space = try waiting(height: 5, gravity: .zero)
        XCTAssertFalse(wakes(space, .zero))
        XCTAssertFalse(wakes(space, [0.059, 0, 0]))
        XCTAssertTrue(wakes(space, [0.061, 0, 0]))
    }

    func testWhatWakesReallyMovesAndWhatSleepsOnWouldNotHave() throws {
        // The same body, awake from the start, tells what the force does to it.
        for push in [4.7, 5.2] {
            var world = try RigidWorld.test([(.test(.box([0.5, 0.5, 0.5])), .at(0, 0.5)), (.test(.floor, mass: 0), .at(0, 0))])
            for _ in 0..<384 {
                world.feel { _ in (air: .zero, push: [push, 0, 0]) }
                try world.step(step)
            }
            XCTAssertEqual(world.states[0].pose.position.x > 0.1, wakes(try waiting(), [push, 0, 0]), "\(push)")
        }
    }

    func testTallThingsTipBeforeTheySlide() throws {
        // Five times as tall as it is wide, it falls at a fifth of its weight. Friction alone would hold two and a half times that.
        let tall = try waiting([0.2, 1, 0.2])
        XCTAssertFalse(wakes(tall, [1.9, 0, 0]))
        XCTAssertTrue(wakes(tall, [2.1, 0, 0]))
        var falling = tall
        for _ in 0..<384 {
            falling.feel { _ in (air: .zero, push: [2.1, 0, 0]) }
            try falling.step(step)
        }
        XCTAssertLessThan(falling.states[0].pose.position.y, 0.9)
        // Lying down it stays.
        XCTAssertFalse(wakes(try waiting([1, 0.2, 0.2]), [2.1, 0, 0]))
    }

    func testAWeakForceThatGrowsWakesOnTime() throws {
        var world = try waiting()
        for n in 1...600 {
            let push = 0.01 * Double(n)
            world.feel { _ in (air: .zero, push: [push, 0, 0]) }
            guard !world.states[0].isAsleep else { continue }
            // It looks again whenever the force has changed by 0.05.
            XCTAssertEqual(push, 0.5 * 9.81 + RigidWorld.leastPull, accuracy: 0.06)
            return
        }
        XCTFail("It never woke.")
    }

    // MARK: Tipping in any direction

    private static let slab: SIMD3<Double> = [0.12, 1, 0.5]

    private func turn(_ degrees: Double) -> simd_quatd { simd_quatd(angle: degrees * .pi / 180, axis: [0, 1, 0]) }

    /// A tall slab on the floor, turned about the vertical.
    private func slab(_ degrees: Double, asleep: Bool = true) throws -> RigidWorld {
        try RigidWorld.test([(.test(.box(Self.slab), friction: 0.75, asleep: asleep), .at(0, 1, turn: turn(degrees))), (.test(.floor, mass: 0, friction: 0.75), .at(0, 0))])
    }

    /// The least push along the unit vector `way` that wakes the first body, or infinity if 6 m/s² do not.
    private func leastPush(_ world: RigidWorld, _ way: SIMD3<Double>) -> Double {
        var low = 0.0, high = 6.0
        guard wakes(world, way * high) else { return .infinity }
        while high - low > 1e-7 {
            let middle = (low + high) / 2
            if wakes(world, way * middle) { high = middle } else { low = middle }
        }
        return high
    }

    /// Two seconds under a steady push. Tells after which step it woke, and where it ended.
    private func pushed(_ world: RigidWorld, _ push: SIMD3<Double>, steps: Int = 384) throws -> (woke: Int?, state: PhysicsBodyState, tilt: Double) {
        var world = world, woke: Int?
        for n in 1...steps {
            world.feel { _ in (air: .zero, push: push) }
            try world.step(step)
            if woke == nil, !world.states[0].isAsleep { woke = n }
        }
        let state = world.states[0]
        return (woke, state, acos(simd_clamp(state.pose.rotation.act([0, 1, 0]).y, -1, 1)) * 180 / .pi)
    }

    func testATurnedSlabTipsLikeAStraightOne() throws {
        // 0.12 m from the middle to the edge and 1 m up. The margin is the limit of rest at the end of that arm.
        let limit = 0.12 * 9.81 + RigidWorld.leastPull * simd_length(SIMD2(0.12, 1.0))
        for degrees in Array(stride(from: 0.0, to: 360, by: 15)) + [1, 7.3, 44.9, 89, 211.7] {
            let world = try slab(degrees), way = turn(degrees).act([1, 0, 0])
            XCTAssertEqual(leastPush(world, way), limit, accuracy: 1e-5, "\(degrees)")
            XCTAssertEqual(leastPush(world, -way), limit, accuracy: 1e-5, "\(degrees)")
            XCTAssertFalse(wakes(world, way * 0.6), "\(degrees)")
            XCTAssertTrue(wakes(world, way * 2.3), "\(degrees)")
            XCTAssertTrue(wakes(world, way * 8.2), "\(degrees)")
        }
    }

    func testATurnedSlabEndsLikeOneThatWasAwake() throws {
        for degrees in [0.0, 22.5, 45, 90] {
            let way = turn(degrees).act([1, 0, 0])
            let weak = try pushed(slab(degrees), way * 0.6)
            XCTAssertNil(weak.woke, "\(degrees)")
            XCTAssertEqual(weak.state.pose.position, [0, 1, 0], "\(degrees)")
            XCTAssertLessThan(try pushed(slab(degrees, asleep: false), way * 0.6).tilt, 0.01, "\(degrees)")
            for push in [2.3, 8.2] {
                let waited = try pushed(slab(degrees), way * push), awake = try pushed(slab(degrees, asleep: false), way * push)
                XCTAssertEqual(waited.woke, 1, "\(degrees), \(push)")
                XCTAssertEqual(waited.tilt, 90, accuracy: 0.01, "\(degrees), \(push)")
                XCTAssertEqual(waited.state.pose.position.y, 0.12, accuracy: 1e-3, "\(degrees), \(push)")
                XCTAssertLessThan(simd_distance(waited.state.pose.position, awake.state.pose.position), 1e-9, "\(degrees), \(push)")
            }
        }
    }

    func testAPushAcrossTheCornerTipsOverTheNearestEdge() throws {
        // It falls over the edge that the push reaches first, not over the corner that lies farthest along the push.
        for (degrees, angle) in [0.0, 30].flatMap({ d in [20.0, 45, 60, 70, 110, 160, 200, 300].map { (d, $0) } }) {
            let local = turn(angle).act([1, 0, 0]), way = turn(degrees).act(local)
            let limit = min(0.12 / abs(local.x), 0.5 / abs(local.z)) * 9.81
            let world = try slab(degrees), least = leastPush(world, way), label = "\(degrees), \(angle)"
            XCTAssertGreaterThan(least, limit, label)
            XCTAssertLessThan(least, limit * 1.1, label)
            for push in [0.85 * limit, 1.25 * limit] {
                // Without anything that keeps it asleep, the same push tells whether it falls.
                let awake = try pushed(slab(degrees, asleep: false), way * push)
                XCTAssertEqual(awake.tilt > 10, wakes(world, way * push), "\(label), \(push)")
            }
        }
    }

    func testTippingDoesNotDependOnPlaceOrDirection() throws {
        // The whole scene is turned any way and moved far off, its gravity too. Only what waits is looked at.
        let push = simd_normalize(SIMD3<Double>(1, 0, 0.4)), least = try leastPush(slab(0), push)
        for (axis, degrees) in [([0, 1, 0], 45), ([1, 0, 0], 90), ([1, 2, 3], 77), ([-3, 1, 0.5], 200)] as [(SIMD3<Double>, Double)] {
            for place in [SIMD3<Double>.zero, [1000, -40, 3000]] {
                let all = simd_quatd(angle: degrees * .pi / 180, axis: simd_normalize(axis))
                let state = PhysicsBodyState(pose: .init(position: place, rotation: all))
                let world = try RigidWorld.test([(.test(.box(Self.slab), friction: 0.75, asleep: true), state)], gravity: all.act(RigidWorld.earth))
                XCTAssertEqual(leastPush(world, all.act(push)), least, accuracy: 1e-5, "\(axis), \(place)")
            }
        }
    }

    func testEveryKindOfShapeTipsTheSameWhenTurned() throws {
        let h = Self.slab
        let corners = (0..<8).map { h * SIMD3($0 & 1 == 0 ? -1 : 1, $0 & 2 == 0 ? -1 : 1, $0 & 4 == 0 ? -1 : 1) }
        // The slab again out of two parts, one of them off the middle.
        let halves = PhysicsJoinedCollider([.box(half: [0.12, 1, 0.2], center: [0, 0, -0.3]), .box(half: [0.12, 1, 0.3], center: [0, 0, 0.2])])
        let straight = try leastPush(slab(0), [1, 0, 0])
        let shapes: [(name: String, shape: any PhysicsCollider)] = [
            ("box", PhysicsConvexCollider.box(half: h)), ("hull", try PhysicsConvexCollider.hull(corners)), ("joined", halves),
            ("cylinder", PhysicsConvexCollider.cylinder(radius: 0.12, half: 1))]
        for (name, shape) in shapes {
            for degrees in [0.0, 30, 45, 90, 135] {
                var body = PhysicsBody.test(.box(h), friction: 0.75, asleep: true)
                body.collider = shape
                let world = try RigidWorld.test([(body, .at(0, 1, turn: turn(degrees)))])
                XCTAssertEqual(leastPush(world, turn(degrees).act([1, 0, 0])), straight, accuracy: 1e-5, "\(name), \(degrees)")
            }
        }
    }

    func testACylinderTipsAlikeInEveryDirection() throws {
        func cylinder(asleep: Bool) throws -> RigidWorld {
            var body = PhysicsBody.test(.box(.one), friction: 0.75, asleep: asleep), ground = PhysicsBody.test(.floor, mass: 0, friction: 0.75)
            body.collider = PhysicsConvexCollider.cylinder(radius: 0.2, half: 1)
            ground.collider = PhysicsColliders.ground(height: 0)
            return try RigidWorld.test([(body, .at(0, 1)), (ground, .at(0, 0))])
        }
        let limit = 0.2 * 9.81 + RigidWorld.leastPull * simd_length(SIMD2(0.2, 1.0)), waiting = try cylinder(asleep: true), awake = try cylinder(asleep: false)
        for degrees in stride(from: 0.0, to: 360, by: 7.5) {
            XCTAssertEqual(leastPush(waiting, turn(degrees).act([1, 0, 0])), limit, accuracy: 1e-5, "\(degrees)")
        }
        for degrees in [0.0, 22.5, 45, 90] {
            let push = turn(degrees).act([1, 0, 0]) * 2.45
            let end = try pushed(waiting, push, steps: 576), other = try pushed(awake, push, steps: 576)
            XCTAssertEqual(end.woke, 1, "\(degrees)")
            XCTAssertEqual(end.tilt, 90, accuracy: 0.01, "\(degrees)")
            XCTAssertEqual(end.state.pose.position.y, 0.2, accuracy: 1e-3, "\(degrees)")
            XCTAssertLessThan(simd_distance(end.state.pose.position, other.state.pose.position), 1e-9, "\(degrees)")
            XCTAssertNil(try pushed(waiting, push * 0.4, steps: 576).woke, "\(degrees)")
            XCTAssertLessThan(try pushed(awake, push * 0.4, steps: 576).tilt, 0.01, "\(degrees)")
        }
    }

    /// Where a tall box is in every frame of a bake, seen as if box and field had not been turned.
    private func bakedBox(_ degrees: Double, asleep: Bool, pull: Double?) throws -> [(place: SIMD3<Double>, up: SIMD3<Double>)] {
        var doc = DocumentSnapshot.makeEmpty()
        doc.physics = ScenePhysics(world: .init(endFrame: 48))
        func add(_ object: SceneObject) {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        let mesh = MeshHandle.cube(size: [0.24, 2, 1]), rotation = Quatd(axis: [0, 1, 0], angleDegrees: degrees)
        doc.meshes[mesh.meshID] = mesh
        let box = SceneObject(name: "Box", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 1, 0], rotation: rotation, scale: .one),
                              kind: .mesh(.init(meshID: mesh.meshID)), physics: ObjectPhysics(shape: .box, friction: 0.7, startsAsleep: asleep))
        add(box)
        if let pull {
            add(SceneObject(name: "Pull", collectionID: doc.rootCollectionID,
                            transform: Transform(translation: turn(degrees).act([50, 0, 0]) + [0, 1, 0], rotation: .identity, scale: .one), kind: .empty,
                            forceField: ForceField(kind: .attraction, strength: pull, radius: nil)))
        }
        let bake = try PhysicsRun.bake(doc)
        doc = try DocumentReducer.apply(command: .setPhysicsResult(bake), to: doc, selection: SelectionState()).get().snapshot
        return try (0...48).map { frame in
            let pose = AnimationEvaluator.evaluate(snapshot: doc, clipID: bake.clip.id, frame: frame)
            let m = try XCTUnwrap(AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)[box.id]), back = turn(-degrees)
            return (back.act([m[3].x, m[3].y, m[3].z]), back.act([m[1].x, m[1].y, m[1].z]))
        }
    }

    func testABakeTipsAWaitingBoxHoweverTheSceneIsTurned() throws {
        for pull in [2.3, 5] {
            let straight = try bakedBox(0, asleep: false, pull: pull)
            for degrees in [0.0, 45, 90] {
                let waited = try bakedBox(degrees, asleep: true, pull: pull), awake = try bakedBox(degrees, asleep: false, pull: pull), label = "\(pull), \(degrees)"
                XCTAssertEqual(waited[48].place.y, 0.12, accuracy: 1e-3, label)
                XCTAssertLessThan(abs(waited[48].up.y), 1e-3, label)
                for frame in 0...48 {
                    // The whole way, not just the end: as if it had been awake, and as if nothing had been turned.
                    XCTAssertLessThan(simd_distance(waited[frame].place, awake[frame].place), 1e-6, "\(label), \(frame)")
                    XCTAssertLessThan(simd_distance(waited[frame].up, awake[frame].up), 1e-6, "\(label), \(frame)")
                    XCTAssertLessThan(simd_distance(waited[frame].place, straight[frame].place), 0.02, "\(label), \(frame)")
                    XCTAssertLessThan(simd_distance(waited[frame].up, straight[frame].up), 0.02, "\(label), \(frame)")
                }
            }
        }
        for (degrees, asleep) in [(0.0, true), (45, true), (90, true), (0, false), (45, false), (90, false)] {
            for frame in try bakedBox(degrees, asleep: asleep, pull: nil) {
                XCTAssertLessThan(simd_distance(frame.place, [0, 1, 0]), 1e-3, "\(degrees), \(asleep)")
                XCTAssertGreaterThan(frame.up.y, 0.99999, "\(degrees), \(asleep)")
            }
        }
    }

    /// Boxes of one kilogram for each unit of volume that are bonded one to the next, turned together.
    private func bonded(_ parts: [(half: SIMD3<Double>, place: SIMD3<Double>)], _ degrees: Double) throws -> RigidWorld {
        let q = turn(degrees)
        let joints = parts.indices.dropFirst().map { i in
            let middle = (parts[i].place + parts[i - 1].place) / 2
            return RigidJoint(settings: PhysicsJoint(name: "Bond", kind: .fixed, first: ObjectID()), first: i - 1, second: i, frameA: .init(position: middle - parts[i - 1].place),
                              frameB: .init(position: middle - parts[i].place), bond: 0.01)
        }
        return try RigidWorld.test(parts.map { part in
            let place = q.act(part.place)
            return (.test(.box(part.half), mass: 8 * part.half.x * part.half.y * part.half.z, friction: 0.75, asleep: true), .at(place.x, place.y, place.z, turn: q))
        }, joints: joints)
    }

    func testBondedPiecesTipTogetherWhenTurned() throws {
        let whole = try leastPush(slab(0), [1, 0, 0])
        for degrees in [0.0, 17, 45, 90, 225] {
            let way = turn(degrees).act([1, 0, 0])
            // The slab in two halves, one on top of the other.
            let stack = try bonded([([0.12, 0.5, 0.5], [0, 0.5, 0]), ([0.12, 0.5, 0.5], [0, 1.5, 0])], degrees)
            XCTAssertTrue(stack.hasBonds)
            XCTAssertEqual(leastPush(stack, way), whole, accuracy: 1e-5, "\(degrees)")
            var moved = stack
            moved.feel { _ in (air: .zero, push: way * 2.3) }
            XCTAssertTrue(moved.states.allSatisfy { !$0.isAsleep }, "\(degrees)")
            // A foot on one side holds it there, but not on the other side.
            func foot(_ degrees: Double) throws -> RigidWorld { try bonded([([0.12, 1, 0.5], [0, 1, 0]), ([0.1, 0.05, 0.5], [0.22, 0.05, 0])], degrees) }
            XCTAssertFalse(wakes(try foot(degrees), way * 2.3), "\(degrees)")
            XCTAssertTrue(wakes(try foot(degrees), way * -2.3), "\(degrees)")
            XCTAssertEqual(leastPush(try foot(degrees), way), leastPush(try foot(0), [1, 0, 0]), accuracy: 1e-5, "\(degrees)")
        }
    }

    func testAnUnevenPullTipsBondedPiecesWithoutPushingThem() throws {
        // One end is lifted and the other pressed down by the same force, so that all in all nothing pushes.
        for degrees in [0.0, 45, 120] {
            let world = try bonded([([0.5, 0.2, 0.2], [-0.5, 0.2, 0]), ([0.5, 0.2, 0.2], [0.5, 0.2, 0])], degrees), along = turn(degrees).act([1, 0, 0])
            for (pull, falls) in [(15.0, false), (25.0, true)] {
                var world = world
                world.feel { place in (air: .zero, push: [0, simd_dot(place, along) > 0 ? pull : -pull, 0]) }
                XCTAssertEqual(!world.states[0].isAsleep, falls, "\(degrees), \(pull)")
            }
        }
    }

    // MARK: What things really stand on

    private typealias Thing = (shape: any PhysicsCollider, state: PhysicsBodyState)

    /// Things of one kilogram each, bonded one to the next, on level ground or on what is given instead.
    private func standing(_ things: [Thing], on ground: [Thing] = [(PhysicsColliders.ground(height: 0), .at(0, 0))], asleep: Bool = true) throws -> RigidWorld {
        func body(_ shape: any PhysicsCollider, mass: Double) -> PhysicsBody {
            var body = PhysicsBody.test(.floor, mass: mass, friction: 0.75, asleep: asleep && mass > 0)
            body.collider = shape
            return body
        }
        let joints = things.indices.dropFirst().map { i -> RigidJoint in
            let (a, b) = (things[i - 1].state.pose, things[i].state.pose), middle = (a.position + b.position) / 2
            return RigidJoint(settings: PhysicsJoint(name: "Bond", kind: .fixed, first: ObjectID()), first: i - 1, second: i, frameA: .init(position: a.local(middle), rotation: a.rotation.inverse),
                              frameB: .init(position: b.local(middle), rotation: b.rotation.inverse), bond: 0.01)
        }
        return try RigidWorld.test(things.map { (body($0.shape, mass: 1), $0.state) } + ground.map { (body($0.shape, mass: 0), $0.state) }, joints: joints)
    }

    /// A beam across the top of a post, one kilogram each, turned about the vertical.
    private func tee(_ degrees: Double) -> [Thing] {
        [(PhysicsConvexCollider.box(half: [0.1, 1, 0.25]), .at(0, 1, turn: turn(degrees))), (PhysicsConvexCollider.box(half: [1, 0.1, 0.25]), .at(0, 2.1, turn: turn(degrees)))]
    }

    /// The least push that wakes it is the one that tips or rolls it when it is awake: a tenth less does nothing, a tenth more does.
    private func checkLeast(_ things: [Thing], _ way: SIMD3<Double>, _ expected: Double, _ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let world = try standing(things), awake = try standing(things, asleep: false)
        XCTAssertEqual(leastPush(world, way), expected, accuracy: 0.002 * expected + 1e-3, label, file: file, line: line)
        for (share, moves) in [(0.9, false), (1.1, true)] {
            XCTAssertEqual(wakes(world, way * expected * share), moves, "\(label), \(share)", file: file, line: line)
            let end = try pushed(awake, way * expected * share, steps: 960)
            let moved = simd_distance(end.state.pose.position, awake.states[0].pose.position)
            XCTAssertEqual(moved > 0.05 || end.tilt > 5, moves, "\(label), \(share), awake", file: file, line: line)
        }
    }

    func testATopWiderThanItsFootTipsAboutTheFoot() throws {
        // The middle is 1.55 m up and the foot reaches 0.1 m from it, whatever the beam above does.
        let limit = (0.1 * 9.81 + RigidWorld.leastPull * simd_length(SIMD2(0.1, 1.55))) / 1.55
        for degrees in [0.0, 30, 45, 90, 200] {
            let world = try standing(tee(degrees)), way = turn(degrees).act([1, 0, 0])
            for side in [way, -way] {
                XCTAssertEqual(leastPush(world, side), limit, accuracy: 2e-3, "\(degrees)")
                XCTAssertNil(try pushed(world, side * 0.6).woke, "\(degrees)")
                XCTAssertLessThan(try pushed(standing(tee(degrees), asleep: false), side * 0.6).tilt, 0.05, "\(degrees)")
                let waited = try pushed(world, side * 0.8, steps: 576), awake = try pushed(standing(tee(degrees), asleep: false), side * 0.8, steps: 576)
                XCTAssertEqual(waited.woke, 1, "\(degrees)")
                XCTAssertGreaterThan(waited.tilt, 45, "\(degrees)")
                XCTAssertLessThan(simd_distance(waited.state.pose.position, awake.state.pose.position), 1e-9, "\(degrees)")
            }
        }
    }

    func testNarrowTipsFallAndRoundThingsRoll() throws {
        // A block that is ten times as wide at the top as at the bottom.
        var corners = [SIMD3<Double>]()
        for x in [-1.0, 1] { for z in [-0.25, 0.25] { corners += [SIMD3(0.1 * x, 0, z), SIMD3(x, 2, z)] } }
        let middle = try PhysicsConvexCollider.hull(corners).center, wedge = try PhysicsConvexCollider.hull(corners.map { $0 - middle })
        let limit = (0.1 * 9.81 + RigidWorld.leastPull * simd_length(SIMD2(0.1, middle.y))) / middle.y
        try checkLeast([(wedge, .at(0, middle.y))], [1, 0, 0], limit, "wedge")
        // What touches the ground in a line or a point has nothing to tip over. Only the limit of rest is left.
        let lying = simd_quatd(angle: .pi / 2, axis: [1, 0, 0]), roller = PhysicsConvexCollider.cylinder(radius: 0.5, half: 1)
        for degrees in [0.0, 25, 90] {
            let world = try standing([(roller, .at(0, 0.5, turn: turn(degrees) * lying))]), way = turn(degrees).act([1, 0, 0])
            XCTAssertFalse(wakes(world, way * 0.055), "\(degrees)")
            XCTAssertEqual(leastPush(world, way), RigidWorld.leastPull, accuracy: 0.01, "\(degrees)")
            XCTAssertFalse(wakes(world, turn(degrees).act([0, 0, 6])), "\(degrees)")
        }
        for (name, shape, height) in [("ball", PhysicsConvexCollider.sphere(radius: 0.5), 0.5), ("capsule", .capsule(radius: 0.2, halfLine: 0.6), 0.8)] {
            let world = try standing([(shape, .at(0, height))])
            XCTAssertFalse(wakes(world, [0.055, 0, 0]), name)
            XCTAssertEqual(leastPush(world, [1, 0, 0]), RigidWorld.leastPull, accuracy: 0.01, name)
        }
        let rolled = try pushed(standing([(roller, .at(0, 0.5, turn: lying))]), [0.3, 0, 0])
        XCTAssertEqual(rolled.woke, 1)
        XCTAssertGreaterThan(rolled.state.pose.position.x, 0.2)
    }

    func testWhatIsCarriedElsewhereStaysWhereItIs() throws {
        let cube = PhysicsConvexCollider.box(half: [0.5, 0.5, 0.5]), ground = PhysicsColliders.ground(height: 0), ball = PhysicsConvexCollider.sphere(radius: 0.5)
        func check(_ name: String, _ things: [Thing], on support: [Thing], _ push: SIMD3<Double>) throws {
            XCTAssertFalse(wakes(try standing(things, on: support), push), name)
            let end = try pushed(standing(things, on: support, asleep: false), push).state.pose.position
            XCTAssertLessThan(simd_distance(end, things[0].state.pose.position), 0.01, "\(name), awake")
        }
        // The lowest point of a box on a slope is only an edge, but the whole face carries it.
        for degrees in [0.1, 5, 20] {
            let slope = simd_quatd(angle: degrees * .pi / 180, axis: [0, 0, 1]), place = slope.act([0, 0.5, 0])
            for push in [1.0, -1.0] { try check("slope \(degrees)", [(cube, .at(place.x, place.y, turn: slope))], on: [(ground, .at(0, 0, turn: slope))], [push, 0, 0]) }
        }
        // Between two blocks nothing is below the middle.
        let block = PhysicsConvexCollider.box(half: [0.1, 0.25, 0.25])
        try check("bridge", [(PhysicsConvexCollider.box(half: [1, 0.1, 0.25]), .at(0, 0.6))], on: [(ground, .at(0, 0)), (block, .at(-0.8, 0.25)), (block, .at(0.8, 0.25))], [3, 0, 0])
        // A wall stops what is pushed against it, but not what is pushed away from it.
        let wall: Thing = (PhysicsConvexCollider.box(half: [0.5, 2, 1]), .at(1, 2))
        try check("wall", [(ball, .at(0, 0.5))], on: [(ground, .at(0, 0)), wall], [3, 0, 0])
        XCTAssertTrue(wakes(try standing([(ball, .at(0, 0.5))], on: [(ground, .at(0, 0)), wall]), [-0.1, 0, 0]))
        // In mid air it waits as before.
        XCTAssertFalse(wakes(try standing([(ball, .at(0, 3))]), [3, 0, 0]))
    }

    /// Loose things of one kilogram on level ground, next to what is fixed. Tells how far each goes in two seconds of a weak push along x.
    private func rolled(_ things: [Thing], fixed: [Thing] = [], asleep: Bool = true) throws -> [Double] {
        func body(_ thing: Thing, mass: Double) -> (PhysicsBody, PhysicsBodyState) {
            var body = PhysicsBody.test(.floor, mass: mass, friction: 0.75, asleep: asleep && mass > 0)
            body.collider = thing.shape
            return (body, thing.state)
        }
        var world = try RigidWorld.test(things.map { body($0, mass: 1) } + ([(PhysicsColliders.ground(height: 0), .at(0, 0))] + fixed).map { body($0, mass: 0) })
        for _ in 0..<384 {
            world.feel { _ in (air: .zero, push: [0.08, 0, 0]) }
            try world.step(step)
        }
        return things.indices.map { world.states[$0].pose.position.x - things[$0].state.pose.position.x }
    }

    func testWhatIsAheadHoldsNothingBackOnceItLeaves() throws {
        let ball = PhysicsConvexCollider.sphere(radius: 0.5), wall = PhysicsConvexCollider.box(half: [0.5, 2, 1])
        // Touching, just inside and outside of what the solver calls touching, and as far as it looks for contacts.
        for gap in [0, 0.0019, 0.002, 0.0021, 0.005, 0.0149, 0.02] {
            let row = (0..<4).map { i -> Thing in (ball, .at(Double(i) * (1 + gap), 0.5)) }
            for things in [Array(row[..<2]), row[..<2].reversed(), row, row.reversed()] {
                let waited = try rolled(things), awake = try rolled(things, asleep: false)
                for (a, b) in zip(waited, awake) {
                    XCTAssertGreaterThan(a, 0.1, "\(gap)")
                    XCTAssertEqual(a, b, accuracy: 1e-9, "\(gap)")
                }
            }
            // A wall that stays holds them all, wherever they are in the list.
            let end: Thing = (wall, .at(2 * (1 + gap), 2))
            for things in [Array(row[..<1]), Array(row[..<2]), row[..<2].reversed()] {
                let place = things.count == 1 ? (wall, .at(1 + gap, 2)) : end
                for (a, b) in zip(try rolled(things, fixed: [place]), try rolled(things, fixed: [place], asleep: false)) {
                    XCTAssertEqual(a, b, accuracy: 2.1e-3, "\(gap), wall")
                    XCTAssertLessThan(a, 2 * gap + 1e-3, "\(gap), wall")
                }
            }
        }
    }

    /// How far the thing goes in two seconds of a push along x, while the support is moved along `path` from a quarter second on.
    /// Everything stands on level ground. The support comes before or after the thing in the list of bodies.
    private func way(_ thing: Thing, near support: Thing, supportFirst: Bool, push: Double = 0.08, asleep: Bool = true, _ path: (Double) -> SIMD3<Double>) throws -> Double {
        let all = [(thing, 1.0), (support, 0), ((PhysicsColliders.ground(height: 0), PhysicsBodyState.at(0, 0)), 0)].map { (item: Thing, mass: Double) -> (PhysicsBody, PhysicsBodyState) in
            var body = PhysicsBody.test(.floor, mass: mass, friction: 0.75, asleep: asleep && mass > 0)
            body.collider = item.shape
            return (body, item.state)
        }
        let me = supportFirst ? 2 : 0
        var world = try RigidWorld.test(supportFirst ? all.reversed() : all)
        for n in 1...384 {
            var pose = support.state.pose
            pose.position += path(max(0, Double(n) / 192 - 0.25))
            if pose != world.states[1].pose { world.move(1, to: pose) }
            world.feel { _ in (air: .zero, push: [push, 0, 0]) }
            try world.step(step)
        }
        return simd_distance(world.states[me].pose.position, thing.state.pose.position)
    }

    func testASupportThatLeavesAcrossAGapHoldsNothingBack() throws {
        let ball = PhysicsConvexCollider.sphere(radius: 0.5), small = PhysicsConvexCollider.sphere(radius: 0.2)
        let slope = simd_quatd(angle: .pi / 6, axis: [0, 0, 1])
        // A post with an arm to one side, high above the ground.
        let arm = PhysicsJoinedCollider([.box(half: [0.1, 1, 0.25], center: [-0.35, 0, 0]), .box(half: [0.35, 0.1, 0.25], center: [0.1, 0, 0])])
        for gap in [0, 0.0017, 0.0019, 0.0021, 0.005, 0.0149, 0.016] {
            let far = ((0.7 + gap) * (0.7 + gap) - 0.09).squareRoot(), below = slope.act([0, -0.7 - gap, 0])
            let cases: [(name: String, thing: Thing, support: Thing, push: Double, path: (Double) -> SIMD3<Double>)] = [
                ("ball leaves", (ball, .at(0, 0.5)), (small, .at(far, 0.2)), 0.08, { [0.5 * $0, 0, 0] }),
                ("ball sinks", (ball, .at(0, 0.5)), (small, .at(far, 0.2)), 0.08, { [0, -0.5 * $0, 0] }),
                ("ramp jumps away", (ball, .at(0, 0.5)), (PhysicsConvexCollider.box(half: [1, 0.2, 1]), .at(below.x, 0.5 + below.y, turn: slope)), 0.08, { [$0 > 0 ? 5 : 0, 0, 0] }),
                ("block sinks", (arm, .at(arm.center.x, 1)), (PhysicsConvexCollider.box(half: [0.1, 0.45 - gap / 2, 0.25]), .at(0.35, 0.45 - gap / 2)), 0.8, { [0, -0.9 * min($0, 1), 0] })]
            for (name, thing, support, push, path) in cases {
                for first in [false, true] {
                    let label = "\(name), \(gap), \(first)"
                    XCTAssertGreaterThan(try way(thing, near: support, supportFirst: first, push: push, asleep: false, path), 0.05, "\(label), awake")
                    XCTAssertGreaterThan(try way(thing, near: support, supportFirst: first, push: push, path), 0.05, label)
                    // One that stays still holds it: at once if it touches, or else when the gap is closed.
                    let waited = try way(thing, near: support, supportFirst: first, push: push) { _ in .zero }
                    XCTAssertLessThan(waited, 2.5 * gap + 1e-3, label)
                    if gap < 0.0018 { XCTAssertEqual(waited, 0, label) }
                }
            }
        }
    }

    func testTheSmallOneAheadRollsOffFirst() throws {
        // Both wait and feel the same push. The normal between them points well upwards.
        for gap in [0, 0.0019, 0.0021, 0.005, 0.0149, 0.016] {
            let far = ((0.7 + gap) * (0.7 + gap) - 0.09).squareRoot()
            let pair: [Thing] = [(PhysicsConvexCollider.sphere(radius: 0.5), .at(0, 0.5)), (PhysicsConvexCollider.sphere(radius: 0.2), .at(far, 0.2))]
            for things in [pair, pair.reversed()] {
                for (a, b) in zip(try rolled(things), try rolled(things, asleep: false)) {
                    XCTAssertGreaterThan(a, 0.1, "\(gap)")
                    XCTAssertEqual(a, b, accuracy: 1e-9, "\(gap)")
                }
            }
        }
    }

    func testWhatHoversIsJudgedByEachThingBelowIt() throws {
        let ball = PhysicsConvexCollider.sphere(radius: 0.5), small = PhysicsConvexCollider.sphere(radius: 0.2), ground: Thing = (PhysicsColliders.ground(height: 0), .at(0, 0))
        for gap in [0.0021, 0.005, 0.0149] {
            let far = ((0.7 + gap) * (0.7 + gap) - (0.3 + gap) * (0.3 + gap)).squareRoot(), thing: Thing = (ball, .at(0, 0.5 + gap))
            XCTAssertTrue(wakes(try standing([thing]), [0.08, 0, 0]), "\(gap)")
            // The one ahead is as close as the ground, but only the ground carries it.
            for support in [[ground, (small, .at(far, 0.2))], [(small, .at(far, 0.2)), ground]] { XCTAssertTrue(wakes(try standing([thing], on: support), [0.08, 0, 0]), "\(gap)") }
            // Uphill it takes more than the slope.
            let slope = simd_quatd(angle: 5 * .pi / 180, axis: [0, 0, 1]), place = slope.act([0, 0.5 + gap, 0]), above = try standing([(ball, .at(place.x, place.y))], on: [(PhysicsColliders.ground(height: 0), .at(0, 0, turn: slope))])
            XCTAssertFalse(wakes(above, [0.8, 0, 0]), "\(gap)")
            XCTAssertTrue(wakes(above, [1, 0, 0]), "\(gap)")
            // What stands well goes on waiting in the air.
            XCTAssertFalse(wakes(try standing([(PhysicsConvexCollider.box(half: [0.5, 0.5, 0.5]), .at(0, 0.5 + gap))]), [3, 0, 0]), "\(gap)")
        }
    }

    func testAWallBesideThePushHoldsNothingBack() throws {
        let ball = PhysicsConvexCollider.sphere(radius: 0.5), wall = PhysicsConvexCollider.box(half: [3, 1, 0.5])
        for degrees in stride(from: 0.0, to: 360, by: 7.5) {
            // It runs along the wall in either direction, but not into it.
            let q = turn(degrees), place = q.act([0, 1, 1]), world = try standing([(ball, .at(0, 0.5))], on: [(PhysicsColliders.ground(height: 0), .at(0, 0)), (wall, .at(place.x, 1, place.z, turn: q))])
            for along in [0.08, -0.08] { XCTAssertTrue(wakes(world, q.act([along, 0, 0])), "\(degrees)") }
            XCTAssertFalse(wakes(world, q.act([0, 0, 0.08])), "\(degrees)")
            XCTAssertTrue(wakes(world, q.act([0, 0, -0.08])), "\(degrees)")
        }
    }

    func testOfManyOnlyThoseWithoutAWallLeave() throws {
        // Every third one stands at a wall of its own. The places are mixed, so that the order of the list tells nothing.
        let ball = PhysicsConvexCollider.sphere(radius: 0.5), block = PhysicsConvexCollider.box(half: [0.05, 0.5, 0.5])
        for width in [1.5, 1.001] {
            func place(_ i: Int) -> SIMD3<Double> { [Double(i * 37 % 100 % 10) * 1.5, 0.5, Double(i * 37 % 100 / 10) * width] }
            var ground = PhysicsBody.test(.floor, mass: 0, friction: 0.75)
            ground.collider = PhysicsColliders.ground(height: 0)
            var world = try RigidWorld.test((0..<100).map { i in
                var body = PhysicsBody.test(.floor, friction: 0.75, asleep: true)
                body.collider = ball
                return (body, .at(place(i).x, 0.5, place(i).z))
            } + stride(from: 0, to: 100, by: 3).map { i in
                var body = PhysicsBody.test(.floor, mass: 0)
                body.collider = block
                return (body, .at(place(i).x + 0.55, 0.5, place(i).z))
            } + [(ground, .at(0, 0))])
            for push in [0.08, 0.14, 0.08] {
                world.feel { _ in (air: .zero, push: [push, 0, 0]) }
                for i in 0..<100 { XCTAssertEqual(world.states[i].isAsleep, i % 3 == 0, "\(i), \(push)") }
            }
        }
    }

    // MARK: Weight against push

    /// Where a thing goes in `seconds` of a push along x, or of no field at all, and after which step it woke. The support moves
    /// along `path` from a quarter second on. It comes before or after the thing in the list of bodies.
    private func motion(_ thing: Thing, on support: Thing, floor: Bool = true, supportFirst: Bool, push: Double?, asleep: Bool, seconds: Double = 2, _ path: (Double) -> SIMD3<Double> = { _ in .zero }) throws -> (way: SIMD3<Double>, woke: Int?) {
        func body(_ item: Thing, mass: Double) -> (PhysicsBody, PhysicsBodyState) {
            var body = PhysicsBody.test(.floor, mass: mass, friction: 0.75, asleep: asleep && mass > 0)
            body.collider = item.shape
            return (body, item.state)
        }
        let all = [body(thing, mass: 1), body(support, mass: 0)] + (floor ? [body((PhysicsColliders.ground(height: 0), .at(0, 0)), mass: 0)] : [])
        let me = supportFirst ? all.count - 1 : 0, below = supportFirst ? all.count - 2 : 1
        var world = try RigidWorld.test(supportFirst ? all.reversed() : all), woke: Int?
        for n in 1...Int(seconds * 192) {
            var pose = support.state.pose
            pose.position += path(max(0, Double(n) / 192 - 0.25))
            if pose != world.states[below].pose { world.move(below, to: pose) }
            if let push { world.feel { _ in (air: .zero, push: [push, 0, 0]) } }
            try world.step(step)
            if woke == nil, !world.states[me].isAsleep { woke = n }
        }
        return (world.states[me].pose.position - thing.state.pose.position, woke)
    }

    func testABallOnASlopeWaitsOnlyWhileThePushBalancesIt() throws {
        let ball = PhysicsConvexCollider.sphere(radius: 0.5), board = PhysicsConvexCollider.box(half: [6, 0.2, 2])
        for degrees in [5.0, -5] {
            let slope = simd_quatd(angle: degrees * .pi / 180, axis: [0, 0, 1])
            // Uphill along x. This push and the weight together press straight onto the slope.
            let uphill = degrees > 0 ? 1.0 : -1, balance = 9.81 * tan(5 * Double.pi / 180), below = slope.act([0, -0.7, 0])
            for gap in [0, 0.005] {
                let thing: Thing = (ball, .at(0, 5)), support: Thing = (board, .at(below.x * (1 + gap / 0.7), 5 + below.y * (1 + gap / 0.7), turn: slope))
                for first in [false, true] {
                    func run(_ push: Double, asleep: Bool) throws -> (way: SIMD3<Double>, woke: Int?) { try motion(thing, on: support, floor: false, supportFirst: first, push: push * uphill, asleep: asleep) }
                    let label = "\(degrees), \(gap), \(first)"
                    // Exactly balanced it has nowhere to go, awake or not. A gap is closed when it is awake.
                    XCTAssertNil(try run(balance, asleep: true).woke, label)
                    XCTAssertLessThan(simd_length(try run(balance, asleep: false).way), gap * 1.1 + 1e-3, label)
                    // Nearly balanced it stays within the limit of rest, and a breeze is none of its business.
                    for push in [balance - 0.05, balance + 0.05, 0.055, -0.055, 0] { XCTAssertNil(try run(push, asleep: true).woke, "\(label), \(push)") }
                    // Everything else rolls it the same way as when it is awake: down while the weight wins, and up when the push does.
                    for push in [0.065, 0.08, 0.4, balance - 0.08, balance + 0.08, 1.5, 3, -0.08, -1] {
                        let waited = try run(push, asleep: true), awake = try run(push, asleep: false)
                        XCTAssertEqual(waited.woke, 1, "\(label), \(push)")
                        XCTAssertLessThan(simd_distance(waited.way, awake.way), 1e-9, "\(label), \(push)")
                        XCTAssertGreaterThan(awake.way.x * uphill * (push > balance ? 1 : -1), 0.05, "\(label), \(push)")
                    }
                }
            }
        }
    }

    func testAPushUphillDoesNotKeepABallWhereItsRampWas() throws {
        // The thin ramp is closer than what is looked for, but not as close as what the solver calls touching.
        let ball = PhysicsConvexCollider.sphere(radius: 0.5)
        for degrees in [5.0, -5] {
            let slope = simd_quatd(angle: degrees * .pi / 180, axis: [0, 0, 1]), above = slope.act([0, 0.5055, 0])
            let ramp: Thing = (PhysicsConvexCollider.box(half: [1, 0.005, 1]), .at(0, 2, turn: slope)), thing: Thing = (ball, .at(above.x, 2 + above.y))
            for first in [false, true] {
                for push in [0.08, -0.08] {
                    // It sinks, or it is pulled away uphill.
                    for path in [{ [0, -0.5 * $0, 0] }, { [(degrees > 0 ? 2 : -2) * $0, 0, 0] }] as [(Double) -> SIMD3<Double>] {
                        let waited = try motion(thing, on: ramp, supportFirst: first, push: push, asleep: true, path), awake = try motion(thing, on: ramp, supportFirst: first, push: push, asleep: false, path)
                        XCTAssertEqual(waited.woke, 1, "\(degrees), \(first), \(push)")
                        XCTAssertLessThan(awake.way.y, -0.5, "\(degrees), \(first), \(push)")
                        XCTAssertLessThan(simd_distance(waited.way, awake.way), 1e-9, "\(degrees), \(first), \(push)")
                    }
                }
            }
        }
    }

    func testABallThatLeansOnASmallOneRollsBackOffIt() throws {
        // It hangs 5 mm above the floor and touches a small fixed ball ahead, so that it falls back whichever way a weak push goes.
        let side = (0.7 * 0.7 - 0.305 * 0.305).squareRoot(), leaves: (Double) -> SIMD3<Double> = { [2 * $0, 0, 0] }
        let thing: Thing = (PhysicsConvexCollider.sphere(radius: 0.5), .at(0, 0.505))
        for ahead in [1.0, -1] {
            let small: Thing = (PhysicsConvexCollider.sphere(radius: 0.2), .at(side * ahead, 0.2))
            for first in [false, true] {
                for push in [0.08, -0.08] {
                    let waited = try motion(thing, on: small, supportFirst: first, push: push, asleep: true), awake = try motion(thing, on: small, supportFirst: first, push: push, asleep: false)
                    XCTAssertEqual(waited.woke, 1, "\(ahead), \(first), \(push)")
                    XCTAssertLessThan(awake.way.x * ahead, -0.1, "\(ahead), \(first), \(push)")
                    XCTAssertLessThan(simd_distance(waited.way, awake.way), 1e-9, "\(ahead), \(first), \(push)")
                }
                // Without a field, or in a breeze, it waits for a touch. That the small one leaves is one.
                for push in [nil, 0, 0.055, -0.055] as [Double?] { XCTAssertNil(try motion(thing, on: small, supportFirst: first, push: push, asleep: true).woke, "\(ahead), \(first)") }
                XCTAssertEqual(try motion(thing, on: small, supportFirst: first, push: nil, asleep: true, leaves).woke, 49, "\(ahead), \(first)")
            }
        }
    }

    func testAPushBackHoldsWhatIsPastTheEdge() throws {
        // Its middle is 5 cm past the edge and half a metre up, so that it takes a tenth of its weight to hold it.
        let cube: Thing = (PhysicsConvexCollider.box(half: [0.5, 0.5, 0.5]), .at(0.05, 1.5)), shelf: Thing = (PhysicsConvexCollider.box(half: [2, 0.5, 2]), .at(-2, 0.5))
        for first in [false, true] {
            for (push, holds) in [(-0.98, true), (-1.1, true), (-3, true), (-0.8, false), (-0.08, false), (0.08, false)] {
                XCTAssertEqual(try motion(cube, on: shelf, supportFirst: first, push: push, asleep: true).woke == nil, holds, "\(push), \(first)")
                XCTAssertEqual(simd_length(try motion(cube, on: shelf, supportFirst: first, push: push, asleep: false, seconds: 4).way) < 0.05, holds, "\(push), \(first), awake")
            }
        }
    }

    // MARK: Held supports that leave

    /// Where the first of `loose` goes, after which step it woke, and whether it sleeps at the end. The first of `held` moves along
    /// `path` once `wait` steps are over. There is a floor, and the list of bodies can be the other way round.
    private func left(_ loose: [Thing], by held: [Thing], reversed: Bool = false, asleep: Bool = true, wait: Int = 0, push: Double? = nil, seconds: Double = 1,
                      _ path: (Double) -> PhysicsPose) throws -> (way: SIMD3<Double>, woke: Int?, sleeps: Bool) {
        let ground: Thing = (PhysicsColliders.ground(height: 0), .at(0, 0)), things = loose + held + [ground]
        let parts = things.enumerated().map { index, item in
            var body = PhysicsBody.test(.floor, mass: index < loose.count ? 1 : 0, friction: 0.75, asleep: asleep && index < loose.count)
            body.collider = item.shape
            return (body, item.state)
        }
        let me = reversed ? things.count - 1 : 0, mover = reversed ? things.count - 1 - loose.count : loose.count, start = held[0].state.pose
        var world = try RigidWorld.test(reversed ? parts.reversed() : parts), woke: Int?
        for n in 1...Int(seconds * 192) {
            if n > wait {
                let way = path(Double(n - wait) / 192)
                world.move(mover, to: PhysicsPose(position: start.position + way.position, rotation: way.rotation * start.rotation))
            }
            if let push { world.feel { _ in (air: .zero, push: [push, 0, 0]) } }
            try world.step(step)
            if woke == nil, !world.states[me].isAsleep { woke = n }
        }
        return (world.states[me].pose.position - loose[0].state.pose.position, woke, world.states[me].isAsleep)
    }

    private static func shift(_ way: SIMD3<Double>) -> PhysicsPose { PhysicsPose(position: way) }
    private let sinks: (Double) -> PhysicsPose = { shift([0, -4 * $0, 0]) }
    /// So fast that friction cannot take anything along.
    private let slides: (Double) -> PhysicsPose = { shift([8 * $0, 0, 0]) }

    func testAWaitingThingFallsWhenWhatHeldItLeaves() throws {
        let shapes: [(name: String, shape: PhysicsConvexCollider, half: Double)] = [("ball", .sphere(radius: 0.5), 0.5), ("cube", cube, 0.5), ("2 mm cube", .box(half: [0.001, 0.001, 0.001]), 0.001)]
        for gap in [0, 0.0001, 0.0005, 0.001, 0.001999, 0.002, 0.0021] {
            for thickness in [0.01, 0.2] {
                for (name, shape, half) in shapes {
                    let thing: Thing = (shape, .at(0, 2 + gap + half)), support: Thing = (PhysicsConvexCollider.box(half: [1, thickness / 2, 1]), .at(0, 2 - thickness / 2))
                    for (kind, path) in [("sinks", sinks), ("slides", slides)] {
                        var before: SIMD3<Double>?
                        for reversed in [false, true] {
                            let label = "\(name), \(gap), \(thickness), \(kind), \(reversed)"
                            let waited = try left([thing], by: [support], reversed: reversed, path)
                            if gap < 0.002 {
                                let awake = try left([thing], by: [support], reversed: reversed, asleep: false, path)
                                XCTAssertEqual(waited.woke, 1, label)
                                // Something this fast can take a tiny cube along, awake or not.
                                if half > 0.01 || kind == "sinks" { XCTAssertLessThan(awake.way.y, -0.3, label) }
                                XCTAssertLessThan(simd_distance(waited.way, awake.way), 2e-3, label)
                                // It waits for as long as the support does.
                                XCTAssertEqual(try left([thing], by: [support], reversed: reversed, wait: 48, seconds: 0.3, path).woke, 49, label)
                            } else if gap > 0.002 || thickness == 0.01 {
                                XCTAssertNil(waited.woke, label)
                            }
                            // The order of the bodies does not matter, not even at the limit.
                            if let before { XCTAssertEqual(before.y < -0.1, waited.way.y < -0.1, label) }
                            before = waited.way
                        }
                    }
                }
            }
        }
    }

    func testWhatIsBesideOrAboveHoldsNothingUp() throws {
        let gap = 0.001, thin = 0.005, thing: Thing = (cube, .at(0, 3)), still: (Double) -> PhysicsPose = { _ in Self.shift(.zero) }
        let wall: Thing = (PhysicsConvexCollider.box(half: [thin, 0.4, 0.4]), .at(0.5 + thin + gap, 3)), lid: Thing = (PhysicsConvexCollider.box(half: [0.4, thin, 0.4]), .at(0, 3.5 + thin + gap))
        let plate = PhysicsConvexCollider.box(half: [0.4, thin, 0.4]), steep = simd_quatd(angle: 80 * .pi / 180, axis: [0, 0, 1]), side = steep.act([0, -0.5 - thin - gap, 0])
        let cases: [(name: String, thing: Thing, held: Thing, path: (Double) -> PhysicsPose)] = [
            ("wall beside leaves", thing, wall, { Self.shift([$0, 0, 0]) }),
            ("wall slides past", thing, wall, { Self.shift([0, 0, 3 * $0]) }),
            ("wall beside sinks", thing, wall, sinks),
            ("lid leaves", thing, lid, { Self.shift([0, $0, 0]) }),
            // A millimetre lower and a millimetre to the side: it would fall past it.
            ("lower and beside", thing, (plate, .at(0.9 + gap, 2.5 - thin - gap)), sinks),
            ("steeper than anything that carries", (PhysicsConvexCollider.sphere(radius: 0.5), .at(0, 3)), (PhysicsConvexCollider.box(half: [0.4, thin, 0.4]), .at(side.x, 3 + side.y, turn: steep)), sinks),
            // Hangs in the air. Something that was not below it at first passes there.
            ("passes below", thing, (plate, .at(-2, 2.5 - thin - gap)), { Self.shift([4 * $0, 0, 0]) }),
            ("far below", thing, (plate, .at(0, 2)), sinks),
            // A support that is only told where it is, or that shakes by less than a micrometre, does not leave.
            ("stays", thing, (plate, .at(0, 2.5 - thin - gap)), still),
            ("rounding", thing, (plate, .at(0, 2.5 - thin - gap)), { Self.shift([0, 5e-7 * sin(50 * $0), 0]) })]
        for (name, thing, held, path) in cases {
            for reversed in [false, true] {
                let end = try left([thing], by: [held], reversed: reversed, path)
                XCTAssertNil(end.woke, "\(name), \(reversed)")
                XCTAssertEqual(end.way, .zero, "\(name), \(reversed)")
            }
        }
        // One that is just within reach carries it, and so does one that only turns away.
        for reversed in [false, true] {
            XCTAssertEqual(try left([thing], by: [(plate, .at(0.899, 2.5 - thin - gap))], reversed: reversed, sinks).woke, 1)
            XCTAssertEqual(try left([thing], by: [(plate, .at(0, 2.5 - thin - gap))], reversed: reversed) { PhysicsPose(rotation: simd_quatd(angle: $0, axis: [0, 0, 1])) }.woke, 1)
        }
    }

    func testSeveralSupportsAcrossAGap() throws {
        for gap in [0.0001, 0.001, 0.0019] {
            func shelf(_ x: Double, _ half: Double, _ gap: Double) -> Thing { (PhysicsConvexCollider.box(half: [half, 0.005, 1]), .at(x, 1.995 - gap)) }
            let two = PhysicsJoinedCollider([.box(half: [0.1, 0.5, 0.25], center: [-0.4, 0, 0]), .box(half: [0.1, 0.5, 0.25], center: [0.4, 0, 0]), .box(half: [0.3, 0.1, 0.25], center: [0, 0.4, 0])])
            let table: Thing = (two, .at(two.center.x, 2 + two.center.y + 0.5))
            for reversed in [false, true] {
                let label = "\(gap), \(reversed)", thing: Thing = (cube, .at(0, 2.5))
                // One of two goes, and the thing tips off the other.
                for (body, name) in [(thing, "cube"), (table, "table")] {
                    let held = [shelf(0.4, 0.15, gap), shelf(-0.4, 0.15, gap)]
                    let waited = try left([body], by: held, reversed: reversed, sinks), awake = try left([body], by: held, reversed: reversed, asleep: false, sinks)
                    XCTAssertEqual(waited.woke, 1, "\(label), \(name)")
                    XCTAssertLessThan(awake.way.y, -0.2, "\(label), \(name)")
                    XCTAssertLessThan(simd_distance(waited.way, awake.way), 5e-3, "\(label), \(name)")
                }
                // The one that goes only came close. The other touches and carries it: it looks, stays, and goes to sleep again.
                let stays = try left([thing], by: [shelf(0.4, 0.05, gap), shelf(-0.15, 0.4, 0)], reversed: reversed, sinks)
                XCTAssertLessThan(simd_length(stays.way), 1e-3, label)
                XCTAssertTrue(stays.sleeps, label)
                // What fell sleeps on the floor, although its support goes on moving.
                let fallen = try left([thing], by: [shelf(0, 1, gap)], reversed: reversed, seconds: 3, slides)
                XCTAssertEqual(fallen.way.y, -2, accuracy: 0.01, label)
                XCTAssertTrue(fallen.sleeps, label)
            }
        }
    }

    func testABalancedBallWaitsOnASlopeUntilTheSlopeLeaves() throws {
        let ball = PhysicsConvexCollider.sphere(radius: 0.5), balance = 9.81 * tan(5 * Double.pi / 180)
        for degrees in [5.0, -5] {
            let slope = simd_quatd(angle: degrees * .pi / 180, axis: [0, 0, 1])
            for gap in [0.0005, 0.0015] {
                let above = slope.act([0, 0.505 + gap, 0]), thing: Thing = (ball, .at(above.x, 2 + above.y)), ramp: Thing = (PhysicsConvexCollider.box(half: [1, 0.005, 1]), .at(0, 2, turn: slope))
                for reversed in [false, true] {
                    for push in [nil, degrees > 0 ? balance : -balance] {
                        let label = "\(degrees), \(gap), \(reversed), \(push ?? 0)"
                        XCTAssertNil(try left([thing], by: [ramp], reversed: reversed, push: push) { _ in Self.shift(.zero) }.woke, label)
                        let waited = try left([thing], by: [ramp], reversed: reversed, push: push, sinks), awake = try left([thing], by: [ramp], reversed: reversed, asleep: false, push: push, sinks)
                        XCTAssertEqual(waited.woke, 1, label)
                        XCTAssertLessThan(awake.way.y, -1, label)
                        XCTAssertLessThan(simd_distance(waited.way, awake.way), 2e-3, label)
                    }
                }
            }
        }
    }

    func testWhatRestsOnSomethingLooseWakesWithIt() throws {
        // The loose board touches both. The held one below it goes.
        let board: Thing = (PhysicsConvexCollider.box(half: [0.5, 0.005, 0.5]), .at(0, 2.005)), box: Thing = (PhysicsConvexCollider.box(half: [0.2, 0.2, 0.2]), .at(0, 2.21))
        for reversed in [false, true] {
            for gap in [0, 0.001] {
                let end = try left([box, board], by: [(PhysicsConvexCollider.box(half: [1, 0.005, 1]), .at(0, 1.995 - gap))], reversed: reversed, sinks)
                XCTAssertEqual(end.woke, 1, "\(gap), \(reversed)")
                XCTAssertLessThan(end.way.y, -1, "\(gap), \(reversed)")
            }
        }
    }

    func testABakeDropsWhatAKeyedPlateHeld() throws {
        func fall(asleep: Bool) throws -> [Double] {
            var doc = DocumentSnapshot.makeEmpty()
            doc.physics = ScenePhysics(world: .init(endFrame: 48))
            func add(_ name: String, _ size: SIMD3<Double>, _ place: SIMD3<Double>, _ physics: ObjectPhysics) -> ObjectID {
                let mesh = MeshHandle.cube(size: size)
                let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place, rotation: .identity, scale: .one), kind: .mesh(.init(meshID: mesh.meshID)), physics: physics)
                doc.meshes[mesh.meshID] = mesh
                doc.objects[object.id] = object
                doc.objectOrder.append(object.id)
                doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
                return object.id
            }
            let box = add("Box", .one, [0, 3.001, 0], ObjectPhysics(shape: .box, startsAsleep: asleep)), plate = add("Plate", [2, 0.01, 2], [0, 2.495, 0], ObjectPhysics(kind: .obstacle, shape: .box))
            let keys = [(0, 0.0), (8, 0), (9, 6), (48, 6)].map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: 24), value: .vec3([$0.1, 2.495, 0])) }
            let clip = AnimationClip(name: "Pulled away", fps: 24, startFrame: 0, endFrame: 48, tracks: [AnimationTrack(target: .objectTranslation(plate), keyframes: keys)])
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
            let bake = try PhysicsRun.bake(doc)
            doc = try DocumentReducer.apply(command: .setPhysicsResult(bake), to: doc, selection: SelectionState()).get().snapshot
            return try [0, 8, 48].map { frame in
                try XCTUnwrap(AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: AnimationEvaluator.evaluate(snapshot: doc, clipID: bake.clip.id, frame: frame))[box])[3].y
            }
        }
        let waited = try fall(asleep: true), awake = try fall(asleep: false)
        XCTAssertEqual(waited[0], waited[1])
        XCTAssertEqual(waited[2], 0.5, accuracy: 0.01)
        XCTAssertEqual(awake[2], 0.5, accuracy: 0.01)
    }

    // MARK: Supports that are let go

    /// The path of a waiting thing while the first supports are held for 24 steps and then let go, and after how many steps it woke.
    /// With `byHand` it is woken that many steps after they are let go: nothing has moved until then, so that both clocks agree.
    private func letGo(_ thing: Thing, _ supports: [Thing], also others: [Thing] = [], reversed: Bool, byHand: Int? = nil, seconds: Double = 0.5) throws -> (path: [SIMD3<Double>], woke: Int?) {
        let things = [thing] + supports + others + [(PhysicsColliders.ground(height: 0), .at(0, 0))]
        let parts = things.enumerated().map { index, item in
            var body = PhysicsBody.test(.floor, mass: index == 0 ? 1 : 0, friction: 0.75, asleep: index == 0)
            body.collider = item.shape
            return (body, item.state)
        }
        func place(_ index: Int) -> Int { reversed ? things.count - 1 - index : index }
        var world = try RigidWorld.test(reversed ? parts.reversed() : parts), path = [SIMD3<Double>](), woke: Int?
        for n in -24..<Int(seconds * 192) {
            if n == 0 { for index in 1...supports.count { world.release(place(index), inverseMass: 1) } }
            if n == byHand { world.current[place(0)].isAsleep = false }
            try world.step(step)
            path.append(world.states[place(0)].pose.position - thing.state.pose.position)
            if woke == nil, !world.states[place(0)].isAsleep { woke = n }
        }
        return (path, woke)
    }

    func testAWaitingThingFallsWhenWhatHeldItIsLetGo() throws {
        let shapes: [(name: String, shape: PhysicsConvexCollider, half: Double)] = [("ball", .sphere(radius: 0.5), 0.5), ("cube", cube, 0.5), ("2 mm cube", .box(half: [0.001, 0.001, 0.001]), 0.001)]
        for degrees in [0.0, 5, 30] {
            let slope = simd_quatd(angle: degrees * .pi / 180, axis: [0, 0, 1])
            for (name, shape, half) in shapes {
                for thickness in [0.01, 0.2] {
                    for gap in [0, 0.0001, 0.001, 0.001999, 0.0021] {
                        let above = slope.act([0, thickness / 2 + gap + half, 0]), thing: Thing = (shape, .at(above.x, 3 + above.y, turn: slope))
                        let plate: Thing = (PhysicsConvexCollider.box(half: [1, thickness / 2, 1]), .at(0, 3, turn: slope))
                        // A second plate lies across the first and reaches into it.
                        let across: Thing = (PhysicsConvexCollider.box(half: [0.2, thickness / 2, 1.5]), .at(0, 2.999))
                        for supports in degrees == 0 ? [[plate], [plate, across]] : [[plate]] {
                            for reversed in [false, true] {
                                let label = "\(name), \(degrees), \(thickness), \(gap), \(supports.count), \(reversed)", waited = try letGo(thing, supports, reversed: reversed)
                                if gap > 0.002 {
                                    if supports.count == 1 { XCTAssertNil(waited.woke, label) }
                                    continue
                                }
                                XCTAssertEqual(waited.woke, 0, label)
                                XCTAssertLessThan(waited.path.last!.y, -0.5, label)
                                // Its support is seen to leave at the end of the first step. Nothing else sets it apart from one that is woken by hand.
                                let awake = try [0, 1].map { try letGo(thing, supports, reversed: reversed, byHand: $0).path }
                                XCTAssertTrue(awake.contains(waited.path), label)
                            }
                        }
                    }
                }
            }
        }
    }

    func testWhatIsLetGoWakesOnlyWhatItCarried() throws {
        let thin = 0.005, thing: Thing = (cube, .at(0, 3)), plate = PhysicsConvexCollider.box(half: [0.4, thin, 0.4])
        for gap in [0.0005, 0.0015] {
            let shelf: Thing = (cube, .at(0, 2.5 - gap - 2 * thin - 0.5))
            let cases: [(name: String, support: Thing, others: [Thing])] = [
                ("stays on its shelf", (plate, .at(0, 2.5 - gap - thin)), [shelf]),
                ("wall beside", (PhysicsConvexCollider.box(half: [thin, 0.4, 0.4]), .at(0.5 + thin + gap, 3)), []),
                ("lower and beside", (plate, .at(0.9 + gap, 2.5 - thin - gap)), []),
                ("far below", (plate, .at(0, 2)), [])]
            for (name, support, others) in cases {
                for reversed in [false, true] {
                    let end = try letGo(thing, [support], also: others, reversed: reversed)
                    XCTAssertNil(end.woke, "\(name), \(gap), \(reversed)")
                    XCTAssertEqual(end.path.last, .zero, "\(name), \(gap), \(reversed)")
                }
            }
            // A board that was never held and only lies down wakes nothing above it.
            for reversed in [false, true] {
                var board = PhysicsBody.test(.floor), box = PhysicsBody.test(.floor, asleep: true)
                board.collider = plate
                box.collider = cube
                let parts = [(box, PhysicsBodyState.at(0, 0.501 + 2 * thin + gap)), (board, .at(0, 0.001 + thin)), (.test(.floor, mass: 0), .at(0, 0))]
                var world = try RigidWorld.test(reversed ? parts.reversed() : parts)
                for _ in 0..<192 { try world.step(step) }
                XCTAssertTrue(world.states[reversed ? 2 : 0].isAsleep, "\(gap), \(reversed)")
                XCTAssertEqual(world.states[reversed ? 2 : 0].pose.position.y, 0.501 + 2 * thin + gap)
            }
        }
    }

    func testMovingOrReleasingAPlateBehindAFixedRampDoesNotStartTheBall() throws {
        let slope = simd_quatd(angle: 5 * .pi / 180, axis: [0, 0, 1])
        func atHeight(_ h: Double) -> PhysicsBodyState {
            let p = slope.act([0, h, 0])
            return .at(p.x, 2 + p.y, p.z, turn: slope)
        }
        // Along the ramp normal the ball touches at 0, the ramp ends at -1 mm and the plate starts at -1.5 mm.
        let ball: Thing = (PhysicsConvexCollider.sphere(radius: 0.5), atHeight(0.5))
        let ramp: Thing = (PhysicsConvexCollider.box(half: [1, 0.0005, 1]), atHeight(-0.0005))
        let plate: Thing = (PhysicsConvexCollider.box(half: [1, 0.005, 1]), atHeight(-0.0065))
        for reversed in [false, true] {
            // Only the first held body moves. With the ramp removed, the same gap must wake the ball.
            let still = try left([ball], by: [plate, ramp], reversed: reversed) { _ in Self.shift(.zero) }
            XCTAssertNil(still.woke, "\(reversed)")
            let bare = try left([ball], by: [plate], reversed: reversed, sinks)
            XCTAssertEqual(bare.woke, 1, "\(reversed)")
            XCTAssertLessThan(bare.way.y, -1, "\(reversed)")
            let keyed = try left([ball], by: [plate, ramp], reversed: reversed, sinks)
            XCTAssertNil(keyed.woke, "keyed, \(reversed)")
            XCTAssertEqual(keyed.way, .zero, "keyed, \(reversed)")
            let awake = try left([ball], by: [plate, ramp], reversed: reversed, asleep: false, sinks)
            XCTAssertLessThan(awake.way.x, -0.05, "awake on the ramp, \(reversed)")

            let free = try letGo(ball, [plate], reversed: reversed)
            XCTAssertEqual(free.woke, 0, "\(reversed)")
            XCTAssertLessThan(try XCTUnwrap(free.path.last).y, -0.5, "\(reversed)")
            let shielded = try letGo(ball, [plate], also: [ramp], reversed: reversed)
            XCTAssertNil(shielded.woke, "released, \(reversed)")
            XCTAssertTrue(shielded.path.allSatisfy { $0 == .zero }, "released, \(reversed)")
            let byHand = try letGo(ball, [plate], also: [ramp], reversed: reversed, byHand: 1)
            XCTAssertLessThan(try XCTUnwrap(byHand.path.last).x, -0.02, "woken on the ramp, \(reversed)")
        }
    }

    func testLettingGoWakesTheWholeJointIslandInTheSameStep() throws {
        // Only the first cube lies over the plate. The second is tied to it and the third is independent.
        var rider = PhysicsBody.test(.floor, asleep: true), plate = PhysicsBody.test(.floor, mass: 0)
        rider.collider = cube
        plate.collider = PhysicsConvexCollider.box(half: [0.25, 0.005, 0.25])
        for reversed in [false, true] {
            func place(_ i: Int) -> Int { reversed ? 3 - i : i }
            let joint = RigidJoint(settings: PhysicsJoint(name: "Tie", kind: .fixed, first: ObjectID()), first: place(0), second: place(1),
                                   frameA: .init(position: [1, 0, 0]), frameB: .init(position: [-1, 0, 0]))
            // A 1 mm gap is outside the plate's 0.2 mm contact band but inside the 2 mm standing gap.
            for (gap, release, wakes) in [(0.0, true, true), (0.001, false, true), (0.001, true, true), (0.0025, true, false)] {
                let y = 2 - 0.005 - gap, label = "\(gap), release \(release), reversed \(reversed)"
                let parts: [(PhysicsBody, PhysicsBodyState)] = [
                    (rider, .at(0, 2.5)), (rider, .at(2, 2.5)), (rider, .at(-2, 2.5)), (plate, .at(0, y))]
                var world = try RigidWorld.test(reversed ? parts.reversed() : parts, joints: [joint])
                func awake() -> [Bool] { (0..<3).map { !world.states[place($0)].isAsleep } }
                try world.step(step)
                XCTAssertEqual(awake(), [false, false, false], "held, \(label)")
                if release { world.release(place(3), inverseMass: 1) }
                else { world.move(place(3), to: Self.shift([0, y - 0.01, 0])) }
                try world.step(step)
                XCTAssertLessThan(world.states[place(3)].pose.position.y, y - 1e-4, "plate left, \(label)")
                XCTAssertEqual(awake(), [wakes, wakes, false], "first step, \(label)")
                try world.step(step)
                XCTAssertEqual(awake(), [wakes, wakes, false], "next step, \(label)")
            }
        }
    }

    func testSupportRemovalAccountsForTheHeightOfASteadyPull() throws {
        // Two equal cubes on a 20 cm lip. The second plate is 1 mm lower, outside the thin
        // plate's contact tolerance. A 3 m/s² pull on the upper cube puts the load 23 cm
        // beyond the middle. The same pull on the lower cube only reaches 8 cm.
        for yaw in [0.0, 37, 90] {
            let rotation = turn(yaw)
            func part(_ half: SIMD3<Double>, _ x: Double, _ y: Double, fixed: Bool = false) -> (PhysicsBody, PhysicsBodyState) {
                var body = PhysicsBody.test(.floor, mass: fixed ? 0 : 1, friction: 0.75, asleep: !fixed)
                body.collider = PhysicsConvexCollider.box(half: half)
                return (body, PhysicsBodyState(pose: PhysicsPose(position: rotation.act([x, y, 0]), rotation: rotation)))
            }
            let parts = [part([0.5, 0.5, 0.5], 0, 2.5), part([0.5, 0.5, 0.5], 0, 3.5),
                         part([0.6, 0.005, 1], -0.4, 1.995, fixed: true), part([0.39, 0.005, 1], 0.61, 1.994, fixed: true)]
            for reverse in [false, true] {
                func index(_ i: Int) -> Int { reverse ? 3 - i : i }
                for release in [false, true] {
                    for top in [false, true] {
                        let label = "yaw \(yaw), reversed \(reverse), release \(release), upper pull \(top)"
                        var world = try RigidWorld.test(reverse ? parts.reversed() : parts)
                        for n in 1...25 {
                            if n == 25 {
                                if release { world.release(index(3), inverseMass: 1) }
                                else {
                                    var pose = parts[3].1.pose
                                    pose.position.y -= 4 * step
                                    world.move(index(3), to: pose)
                                }
                            }
                            world.feel { p in (air: .zero, push: (p.y > 3) == top ? rotation.act([3, 0, 0]) : .zero) }
                            try world.step(step)
                            for i in 0...1 {
                                XCTAssertEqual(world.states[index(i)].isAsleep, n < 25 || !top, "\(label), step \(n), cube \(i)")
                            }
                        }
                    }
                }
            }
        }
    }

    func testOnlyASupportThatMatteredWakesWhatStandsOnOthersToo() throws {
        typealias Part = (shape: any PhysicsCollider, at: SIMD3<Double>, mass: Double)
        func box(_ x: Double, _ y: Double, _ z: Double, _ center: SIMD3<Double> = .zero) -> PhysicsConvexCollider { .box(half: [x, y, z], center: center) }
        func mesh(_ filled: Bool) throws -> any PhysicsCollider {
            let corners: [SIMD3<Double>] = [[-0.5, 0, -0.5], [-0.5, 0, 0.5], [0.5, 0, -0.5], [0.5, 0, 0.5]]
            return try PhysicsColliders.make(.automatic, isObstacle: true, points: filled ? corners : Array(corners.prefix(3)), triangles: filled ? [[0, 1, 2], [2, 1, 3]] : [[0, 1, 2]], gameAsset: [], scale: [1, 1, 1])
        }
        let small = box(0.2, 0.2, 0.2), rider: Part = (small, [0, 3.2, 0], 1), split = [box(0.1, 0.005, 0.3, [-0.2, 0, 0]), box(0.1, 0.005, 0.3, [0.6, 0, 0])]
        // The first shelf touches and carries the middle. The other one, and the plate, are a millimetre lower.
        let carrier: Part = (box(0.15, 0.005, 0.3), [-0.1, 2.995, 0], 0), edge: Part = (box(0.05, 0.005, 0.3), [0.15, 2.994, 0], 0), plate: Part = (box(0.5, 0.005, 0.5), [0, 2.994, 0], 0)
        func over(_ x: Double) -> Part { (small, [x, 3.2, x], 1) }
        func joined(_ parts: [PhysicsConvexCollider]) -> Part { let shape = PhysicsJoinedCollider(parts); return (shape, [0, 2.995, 0] + shape.center, 0) }
        // What waits, whether the second is joined to the first, what stays, what leaves, and whether that lets them fall.
        let cases: [(name: String, loose: [Part], tie: PhysicsJoint.Kind?, stays: Part, goes: Part, falls: Bool)] = try [
            ("edge goes", [rider], nil, carrier, edge, false),
            ("carrier goes", [rider], nil, edge, (carrier.shape, [-0.1, 2.994, 0], 0), true),
            ("joined to what waits in the air", [rider, (small, [-0.6, 3.2, 0], 1)], .ball, carrier, edge, false),
            ("joined to what leans over it", [rider, (small, [0.42, 3.2, 0], 0.5)], .fixed, carrier, edge, true),
            ("under what leans over it", [rider, (small, [0.15, 3.6, 0], 10)], nil, carrier, edge, true),
            ("under what leans away", [rider, (small, [-0.1, 3.6, 0], 10)], nil, carrier, edge, false),
            ("square", [over(0.05)], nil, (mesh(true), [0, 3, 0], 0), plate, false),
            ("triangle", [over(0.05)], nil, (mesh(false), [0, 3, 0], 0), plate, true),
            ("triangle, its own side", [over(-0.05)], nil, (mesh(false), [0, 3, 0], 0), plate, false),
            ("split, one part far away", [rider], nil, joined(split), plate, true),
            ("split, parts reversed", [rider], nil, joined(split.reversed()), plate, true)]
        for (name, loose, tie, stays, goes, falls) in cases {
            for reversed in [false, true] {
                let parts = loose + [stays, goes], last = parts.count - 1
                func place(_ i: Int) -> Int { reversed ? last - i : i }
                func run(release: Bool, asleep: Bool, leaves: Bool = true) throws -> (woke: Bool, drop: Double) {
                    let list = parts.map { part -> (PhysicsBody, PhysicsBodyState) in
                        var body = PhysicsBody.test(.floor, mass: part.mass, friction: 0.75, asleep: asleep && part.mass > 0)
                        body.collider = part.shape
                        return (body, .at(part.at.x, part.at.y, part.at.z))
                    }
                    let joints = tie.map { kind -> [RigidJoint] in
                        let way = (loose[1].at - loose[0].at) / 2
                        return [RigidJoint(settings: PhysicsJoint(name: "Tie", kind: kind, first: ObjectID()), first: place(0), second: place(1), frameA: .init(position: way), frameB: .init(position: -way))]
                    } ?? []
                    var world = try RigidWorld.test(reversed ? list.reversed() : list, joints: joints), woke = false
                    if release, leaves { world.release(place(last), inverseMass: 1) }
                    for n in 1...192 {
                        if !release, leaves { world.move(place(last), to: Self.shift(goes.at - [0, 4 * Double(n) / 192, 0])) }
                        try world.step(step)
                        woke = woke || loose.indices.contains { !world.states[place($0)].isAsleep }
                    }
                    return (woke, loose[0].at.y - world.states[place(0)].pose.position.y)
                }
                for release in [false, true] {
                    let label = "\(name), release \(release), reversed \(reversed)", waited = try run(release: release, asleep: true)
                    XCTAssertEqual(waited.woke, falls, label)
                    if falls { XCTAssertGreaterThan(waited.drop, 0.1, label) } else { XCTAssertEqual(waited.drop, 0, label) }
                    // What waits in the air falls anyway once it is awake.
                    if name != "joined to what waits in the air" {
                        let awake = try run(release: release, asleep: false).drop
                        if falls { XCTAssertGreaterThan(awake, 0.1, "\(label), awake") } else { XCTAssertLessThan(abs(awake), 0.002, "\(label), awake") }
                    }
                }
            }
        }
    }

    func testABakeDropsWhatAPlateHeldUntilItsRelease() throws {
        /// Where a box is in every frame. It waits, or it is held itself until the plate is released.
        func fall(_ size: Double, _ degrees: Double, waits: Bool, boxFirst: Bool) throws -> [SIMD3<Double>] {
            var doc = DocumentSnapshot.makeEmpty()
            doc.physics = ScenePhysics(world: .init(endFrame: 40))
            func make(_ name: String, _ size: SIMD3<Double>, _ place: SIMD3<Double>, _ physics: ObjectPhysics) -> SceneObject {
                let mesh = MeshHandle.cube(size: size)
                doc.meshes[mesh.meshID] = mesh
                // Bodies come in the order of their numbers.
                let id = ObjectID(rawValue: UUID(uuidString: "00000000-0000-0000-0000-00000000000\((name == "Box") == boxFirst ? 1 : 2)")!)
                return SceneObject(id: id, name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place, rotation: Quatd(axis: [0, 0, 1], angleDegrees: degrees), scale: .one), kind: .mesh(.init(meshID: mesh.meshID)), physics: physics)
            }
            let above = simd_quatd(angle: degrees * .pi / 180, axis: [0, 0, 1]).act([0, 0.006 + size / 2, 0])
            let box = make("Box", .init(repeating: size), [above.x, 3 + above.y, 0], ObjectPhysics(shape: .box, startsAsleep: waits, releaseFrame: waits ? nil : 8))
            let plate = make("Plate", [2, 0.01, 2], [0, 3, 0], ObjectPhysics(shape: .box, releaseFrame: 8))
            for object in [box, plate] {
                doc.objects[object.id] = object
                doc.objectOrder.append(object.id)
                doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            }
            let bake = try PhysicsRun.bake(doc)
            doc = try DocumentReducer.apply(command: .setPhysicsResult(bake), to: doc, selection: SelectionState()).get().snapshot
            return try (0...40).map { frame in
                let m = try XCTUnwrap(AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: AnimationEvaluator.evaluate(snapshot: doc, clipID: bake.clip.id, frame: frame))[box.id])
                return [m[3].x, m[3].y, m[3].z]
            }
        }
        for size in [0.002, 0.4] {
            for degrees in [0.0, 5, 30] {
                for first in [false, true] {
                    let label = "\(size), \(degrees), \(first)", waited = try fall(size, degrees, waits: true, boxFirst: first), held = try fall(size, degrees, waits: false, boxFirst: first)
                    XCTAssertLessThan(simd_distance(waited[8], waited[0]), 1e-9, label)
                    XCTAssertLessThan(waited[9].y, waited[8].y - 1e-3, label)
                    // It can come to lie on the plate, which leans on it.
                    XCTAssertLessThan(waited[40].y, 0.7, label)
                    // Until it lands, it is one small step behind at most.
                    for frame in 9...20 { XCTAssertLessThan(simd_distance(waited[frame], held[frame]), 9.81 * Double(frame - 8) / 24 / 192 + 2e-3, "\(label), \(frame)") }
                }
            }
        }
    }

    // MARK: Shelves and ledges

    private let cube = PhysicsConvexCollider.box(half: [0.5, 0.5, 0.5])

    /// The least push that wakes a thing on fixed supports is `expected`, wherever it is in the list. Awake, a tenth less leaves
    /// it where it is, and a tenth more moves it.
    private func checkShelf(_ name: String, _ thing: Thing, on supports: [Thing], along way: SIMD3<Double> = [1, 0, 0], least expected: Double, margin: Double = 0.09, file: StaticString = #filePath, line: UInt = #line) throws {
        func world(supportsFirst: Bool, asleep: Bool) throws -> RigidWorld {
            func body(_ item: Thing, mass: Double) -> (PhysicsBody, PhysicsBodyState) {
                var body = PhysicsBody.test(.floor, mass: mass, friction: 0.75, asleep: asleep && mass > 0)
                body.collider = item.shape
                return (body, item.state)
            }
            let fixed = supports.map { body($0, mass: 0) }, loose = [body(thing, mass: 1)]
            return try RigidWorld.test(supportsFirst ? fixed + loose : loose + fixed)
        }
        for first in [false, true] {
            let me = first ? supports.count : 0, start = try world(supportsFirst: first, asleep: true)
            func wakes(_ push: Double) -> Bool {
                var world = start
                world.feel { _ in (air: .zero, push: way * push) }
                return !world.states[me].isAsleep
            }
            var low = 0.0, high = 7.4
            XCTAssertFalse(wakes(0), "\(name), no push", file: file, line: line)
            XCTAssertFalse(wakes(0.055), "\(name), breeze", file: file, line: line)
            if expected.isInfinite {
                XCTAssertFalse(wakes(7.3), "\(name), \(first)", file: file, line: line)
            } else {
                while high - low > 1e-4 { let middle = (low + high) / 2; if wakes(middle) { high = middle } else { low = middle } }
                // The limit of rest comes on top.
                XCTAssertGreaterThan(high, expected, "\(name), \(first)", file: file, line: line)
                XCTAssertLessThan(high, expected * 1.01 + margin, "\(name), \(first)", file: file, line: line)
            }
            for (push, moves) in expected.isInfinite ? [(7.0, false)] : [(0.9 * expected, false), (1.1 * expected + 0.05, true)] {
                var awake = try world(supportsFirst: first, asleep: false)
                for _ in 0..<576 {
                    awake.feel { _ in (air: .zero, push: way * push) }
                    try awake.step(step)
                }
                XCTAssertEqual(simd_distance(awake.states[me].pose.position, thing.state.pose.position) > 0.05, moves, "\(name), \(first), \(push), awake", file: file, line: line)
            }
        }
    }

    func testAThingAtAnEdgeTipsOverTheEdge() throws {
        // The edge of the shelf is at x = 0 and its top at y = 1. The middle of the cube is half a metre above that.
        let shelf: Thing = (PhysicsConvexCollider.box(half: [2, 0.5, 2]), .at(-2, 0.5))
        for inside in [0.1, 0.02] {
            let thing: Thing = (cube, .at(-inside, 1.5)), limit = inside * 9.81 / 0.5
            try checkShelf("out \(inside)", thing, on: [shelf], least: limit)
            try checkShelf("back \(inside)", thing, on: [shelf], along: [-1, 0, 0], least: .infinity)
            try checkShelf("along \(inside)", thing, on: [shelf], along: [0, 0, 1], least: .infinity)
        }
        try checkShelf("far inside", (cube, .at(-1, 1.5)), on: [shelf], least: .infinity)
        try checkShelf("cylinder", (PhysicsConvexCollider.cylinder(radius: 0.2, half: 0.5), .at(-0.05, 1.5)), on: [shelf], least: 0.05 * 9.81 / 0.5)
        // Another way round everything is the same.
        for degrees in [20.0, 45, 110] {
            let q = turn(degrees), place = q.act([-0.1, 1.5, 0]), under = q.act([-2, 0.5, 0]), way = q.act([1, 0, 0])
            try checkShelf("turned \(degrees)", (cube, .at(place.x, 1.5, place.z, turn: q)), on: [(shelf.shape, .at(under.x, 0.5, under.z, turn: q))], along: way, least: 0.1 * 9.81 / 0.5)
        }
        // Past the edge nothing but its sleep keeps it there: any push that counts at all wakes it.
        XCTAssertFalse(wakes(try standing([(cube, .at(0.05, 1.5))], on: [shelf]), [0.055, 0, 0]))
        for degrees in stride(from: 0.0, to: 360, by: 15) { XCTAssertTrue(wakes(try standing([(cube, .at(0.05, 1.5))], on: [shelf]), turn(degrees).act([0.065, 0, 0])), "\(degrees)") }
    }

    func testANarrowLedgeCarriesOnlyWhereItIs() throws {
        let ledge: Thing = (PhysicsConvexCollider.box(half: [0.05, 0.5, 2]), .at(0, 0.5)), limit = 0.05 * 9.81 / 0.5
        try checkShelf("across", (cube, .at(0, 1.5)), on: [ledge], least: limit)
        try checkShelf("across, back", (cube, .at(0, 1.5)), on: [ledge], along: [-1, 0, 0], least: limit)
        try checkShelf("along", (cube, .at(0, 1.5)), on: [ledge], along: [0, 0, 1], least: .infinity)
        try checkShelf("turned cube", (cube, .at(0, 1.5, turn: turn(20))), on: [ledge], least: limit)
        // Only the part of the push across the ledge counts, for the edge and for the limit of rest.
        let part = cos(70 * Double.pi / 180)
        try checkShelf("askew", (cube, .at(0, 1.5)), on: [ledge], along: turn(-70).act([1, 0, 0]), least: limit / part, margin: RigidWorld.leastPull / part)
        try checkShelf("pedestal", (cube, .at(0, 1.5)), on: [(PhysicsConvexCollider.box(half: [0.2, 0.5, 0.2]), .at(0, 0.5))], least: 0.2 * 9.81 / 0.5)
    }

    /// Check the wake decision before solving, then compare the same scene starting awake.
    private func checkEdgeMotion(_ name: String, _ thing: Thing, on supports: [Thing], push: SIMD3<Double>, tips: Bool,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let start = try standing([thing], on: supports)
        XCTAssertEqual(wakes(start, push), tips, name, file: file, line: line)
        let awake = try pushed(standing([thing], on: supports, asleep: false), push)
        let waited = try pushed(start, push)
        if tips {
            XCTAssertLessThan(awake.state.pose.position.y, thing.state.pose.position.y - 0.05, "\(name), awake", file: file, line: line)
            XCTAssertEqual(waited.woke, 1, name, file: file, line: line)
            XCTAssertLessThan(simd_distance(waited.state.pose.position, awake.state.pose.position), 1e-8, name, file: file, line: line)
        } else {
            XCTAssertLessThan(simd_distance(awake.state.pose.position, thing.state.pose.position), 0.05, "\(name), awake", file: file, line: line)
            XCTAssertNil(waited.woke, name, file: file, line: line)
        }
    }

    func testAWallThatIsNotPushedStillStopsATipTowardsIt() throws {
        // Gravity tips right despite the small leftward push.
        let thing: Thing = (cube, .at(0.05, 1.5)), push = SIMD3<Double>(-0.08, 0, 0)
        let shelf: Thing = (PhysicsConvexCollider.box(half: [2, 0.5, 2]), .at(-2, 0.5))
        let wall = PhysicsConvexCollider.box(half: [0.1, 0.125, 0.3])
        let ahead: Thing = (wall, .at(0.65, 1.175))
        try checkEdgeMotion("no wall", thing, on: [shelf], push: push, tips: true)
        try checkEdgeMotion("back from edge", thing, on: [shelf], push: [-1.1, 0, 0], tips: false)
        for first in [false, true] {
            try checkEdgeMotion("braced, \(first)", thing, on: first ? [ahead, shelf] : [shelf, ahead], push: push, tips: false)
        }
    }

    func testSeveralSupportsCarryTogether() throws {
        let block = PhysicsConvexCollider.box(half: [0.05, 0.5, 0.25]), tall = PhysicsConvexCollider.box(half: [0.5, 1, 0.25])
        try checkShelf("bridge", (PhysicsConvexCollider.box(half: [1, 0.1, 0.25]), .at(0, 1.1)), on: [(block, .at(-0.8, 0.5)), (block, .at(0.8, 0.5))], least: .infinity)
        for x in [0.1, 0.3] { try checkShelf("tall \(x)", (tall, .at(0, 2)), on: [(block, .at(-x, 0.5)), (block, .at(x, 0.5))], least: (x + 0.05) * 9.81) }
        try checkShelf("two tiles", (cube, .at(-0.1, 1.5)), on: [(PhysicsConvexCollider.box(half: [0.1, 0.5, 2]), .at(-0.1, 0.5)), (PhysicsConvexCollider.box(half: [1, 0.5, 2]), .at(-1.2, 0.5))], least: 0.1 * 9.81 / 0.5)
        // Four tiles below, each much smaller than the cube, are a floor. Over them in the air it waits as before.
        let tiles = [-0.25, 0.25].flatMap { x in [-0.25, 0.25].map { z -> Thing in (PhysicsConvexCollider.box(half: [0.25, 0.5, 0.25]), .at(x, 0.5, z)) } }
        try checkShelf("tiles", (cube, .at(0, 1.5)), on: tiles, least: .infinity)
        XCTAssertFalse(wakes(try standing([(cube, .at(0, 1.505))], on: tiles), [3, 0, 0]))
    }

    // MARK: Shattered objects

    private struct Wall {
        var doc: DocumentSnapshot
        var pieces: [ObjectID]
        var field: ObjectID?
    }

    /// A shattered wall of 480 kg that waits on the ground.
    private func wall(strength: Double = ShatterGroup.defaultStrength, _ force: ForceField?, at place: SIMD3<Double> = .zero) throws -> Wall {
        var doc = DocumentSnapshot.makeEmpty()
        doc.physics = ScenePhysics(world: .init(endFrame: 24), joints: [])
        func add(_ object: SceneObject) {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        let mesh = MeshHandle.cube(size: [1, 1, 0.2])
        doc.meshes[mesh.meshID] = mesh
        let whole = SceneObject(name: "Wall", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 0.5, 0], rotation: .identity, scale: .one),
                                kind: .mesh(.init(meshID: mesh.meshID)))
        add(whole)
        let result = try Shatter.result(doc, object: whole.id, settings: .init(pieces: 30, seed: 3, strength: strength, mass: 480))
        doc = try DocumentReducer.apply(command: .shatter(result), to: doc, selection: SelectionState()).get().snapshot
        XCTAssertTrue(result.pieces.allSatisfy { doc.objects[$0.id]?.physics?.startsAsleep == true })
        var field: ObjectID?
        if let force {
            let object = SceneObject(name: "Force", collectionID: doc.rootCollectionID, transform: Transform(translation: place, rotation: .identity, scale: .one),
                                     kind: .empty, forceField: force)
            add(object)
            field = object.id
        }
        return Wall(doc: doc, pieces: result.pieces.map(\.id), field: field)
    }

    private func places(_ bake: PhysicsBake, _ ids: [ObjectID], last: Bool) throws -> [SIMD3<Double>] {
        try ids.map { id in
            let track = try XCTUnwrap(bake.clip.tracks.first { $0.target == .objectTranslation(id) })
            guard case .vec3(let place)? = (last ? track.keyframes.last : track.keyframes.first)?.value else { throw SimulationCacheError("No place.") }
            return place
        }
    }

    /// How far the pieces went at most, and how much the distances between them changed at most.
    private func motion(_ wall: Wall) throws -> (way: Double, apart: Double) {
        let bake = try PhysicsRun.bake(wall.doc), a = try places(bake, wall.pieces, last: false), b = try places(bake, wall.pieces, last: true)
        var apart = 0.0
        for i in a.indices { for j in 0..<i { apart = max(apart, abs(simd_distance(a[i], a[j]) - simd_distance(b[i], b[j]))) } }
        return (zip(a, b).map { simd_distance($0, $1) }.max()!, apart)
    }

    private let blast = ForceField(kind: .attraction, strength: -900, radius: 1.5, falloff: 1)

    func testABlastThrowsAWaitingWallApart() throws {
        let moved = try motion(wall(blast, at: [0, 0.4, 0.6]))
        XCTAssertGreaterThan(moved.way, 1)
        XCTAssertGreaterThan(moved.apart, 0.5)
    }

    func testALightBreezeLeavesItStanding() throws {
        // 8 m/s shakes branches. Turbulence changes all the time, and is looked at again and again.
        for force in [ForceField(kind: .wind, strength: 8), ForceField(kind: .turbulence, strength: 8, scale: 0.5), ForceField(kind: .attraction, strength: -0.5, radius: 20, falloff: 0)] {
            XCTAssertLessThan(try motion(wall(force, at: [0, 0.4, 3])).way, 1e-12, "\(force.kind)")
        }
    }

    func testABlastOutOfReachDoesNothing() throws {
        XCTAssertLessThan(try motion(wall(blast, at: [0, 0.4, 3])).way, 1e-12)
    }

    func testBondsHoldUntilTheyBreak() throws {
        // Strong enough to push the wall over, but far too weak for its bonds.
        let steady = ForceField(kind: .attraction, strength: -8, radius: 20, falloff: 0)
        let whole = try motion(wall(strength: 1e8, steady, at: [0, 0.5, 5]))
        XCTAssertGreaterThan(whole.way, 0.3)
        XCTAssertLessThan(whole.apart, 0.02)
        let broken = try motion(wall(strength: 2000, blast, at: [0, 0.4, 0.6]))
        XCTAssertGreaterThan(broken.apart, 0.5)
    }

    func testABlastAtACornerTearsItOff() throws {
        // It reaches a few pieces at the top. All in all that is too little to move the wall.
        let corner = ForceField(kind: .attraction, strength: -400, radius: 0.35, falloff: 0)
        let moved = try motion(wall(strength: 2000, corner, at: [0.6, 1.1, 0]))
        XCTAssertGreaterThan(moved.apart, 0.05)
        XCTAssertLessThan(try motion(wall(strength: 1e8, ForceField(kind: .attraction, strength: -20, radius: 0.35, falloff: 0), at: [0.6, 1.1, 0])).way, 1e-12)
    }

    func testABlastRepeatsExactly() throws {
        let scene = try wall(blast, at: [0.2, 0.4, 0.6])
        let one = try PhysicsRun.bake(scene.doc), two = try PhysicsRun.bake(scene.doc)
        XCTAssertEqual(one.clip.tracks.map(\.keyframes), two.clip.tracks.map(\.keyframes))
        XCTAssertEqual(one.inputs, two.inputs)
    }

    func testAForceThatIsSwitchedOffChangesNothing() throws {
        var scene = try wall(ForceField(kind: .attraction, strength: 0), at: [0, 0.4, 0.6])
        let off = try PhysicsRun.bake(scene.doc)
        scene.doc.objects[try XCTUnwrap(scene.field)]?.forceField = nil
        let none = try PhysicsRun.bake(scene.doc)
        XCTAssertEqual(off.inputs, none.inputs)
        XCTAssertEqual(off.clip.tracks.map(\.keyframes), none.clip.tracks.map(\.keyframes))
        XCTAssertLessThan(try motion(scene).way, 1e-12)
    }
}
