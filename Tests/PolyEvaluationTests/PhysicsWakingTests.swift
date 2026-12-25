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
