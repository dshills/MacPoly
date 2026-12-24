import Foundation
import simd
import XCTest
import PolyCore
@testable import PolyEvaluation

/// Rigid bodies against closed formulas and the DYN requirements, with exact stand-in shapes.
final class PhysicsSolverTests: XCTestCase {
    private typealias Part = (PhysicsBody, PhysicsBodyState)
    private let cube = TestShape.box([0.5, 0.5, 0.5])
    private let ground: (PhysicsBody, PhysicsBodyState) = (.test(.floor, mass: 0), .at(0, 0))

    private func turned(_ angle: Double, _ axis: SIMD3<Double>) -> simd_quatd { simd_quatd(angle: angle, axis: axis) }

    // MARK: Single bodies

    func testFreeFallDampingAndWind() throws {
        var fall = try RigidWorld.test([(.test(cube), .at(0, 100, 0, velocity: [2, 3, 0]))])
        try fall.run(seconds: 2)
        let state = fall.states[0]
        XCTAssertEqual(state.pose.position.x, 4, accuracy: 1e-9)
        XCTAssertEqual(state.pose.position.y, 100 + 6 - 9.81 * 2, accuracy: 1e-9)
        XCTAssertEqual(state.velocity.y, 3 - 9.81 * 2, accuracy: 1e-9)

        // Half the speed is lost every second, in steps of any size.
        for dt in [1.0 / 24, 1.0 / 192] {
            var slow = try RigidWorld.test([(.test(cube, damping: 0.5), .at(0, 0, 0, velocity: [8, 0, 0], spin: [0, 8, 0]))], gravity: .zero)
            try slow.run(seconds: 2, dt: dt)
            XCTAssertEqual(slow.states[0].velocity.x, 2, accuracy: 1e-9)
            XCTAssertEqual(slow.states[0].angularVelocity.y, 2, accuracy: 1e-9)
        }
        // Damping is measured against the moving air.
        var blown = try RigidWorld.test([(.test(cube, damping: 0.5), .at(0, 0))], gravity: .zero, wind: [10, 0, 0])
        try blown.run(seconds: 1)
        XCTAssertEqual(blown.states[0].velocity.x, 5, accuracy: 1e-9)
    }

    /// A long thin body that tumbles keeps its energy and its angular momentum.
    func testThinBodyTumblesWithoutGainingEnergy() throws {
        let shape = TestShape.box([1, 0.02, 0.05])
        var world = try RigidWorld.test([(.test(shape), .at(0, 0, 0, spin: [40, 3, 10]))], gravity: .zero)
        func momentum() -> SIMD3<Double> {
            let s = world.states[0], r = simd_double3x3(s.pose.rotation)
            return r * shape.inertiaPerMass * r.transpose * s.angularVelocity
        }
        let energy = world.energy, start = momentum()
        try world.run(seconds: 5)
        XCTAssertEqual(world.energy, energy, accuracy: energy * 1e-6)
        XCTAssertLessThan(simd_distance(momentum(), start), simd_length(start) * 0.02)
        XCTAssertEqual(simd_length(world.states[0].pose.position), 0, accuracy: 1e-12)
    }

    func testBounceHeightAndSpeedThreshold() throws {
        for shape in [cube, .sphere(0.5)] {
            for bounce in [0.0, 0.5, 1.0] {
                var world = try RigidWorld.test([ground, (.test(shape, bounce: bounce), .at(0, 2.5))])
                let energy = world.energy
                var hasHit = false, top = 0.0, highest = energy
                try world.run(seconds: 1.5) { world, _ in
                    let s = world.states[1]
                    if s.pose.position.y < 0.51 { hasHit = true }
                    if hasHit { top = max(top, s.pose.position.y - 0.5) }
                    highest = max(highest, world.energy)
                }
                XCTAssertEqual(top, 2 * bounce * bounce, accuracy: 0.03, "\(shape) \(bounce)")
                XCTAssertLessThan(highest, energy + 1e-6)
                XCTAssertLessThan(simd_length(world.states[1].angularVelocity), 1e-3, "A flat landing must not start a spin.")
            }
        }
        // 1 cm gives 0.44 m/s, which is below the threshold.
        var low = try RigidWorld.test([ground, (.test(cube, bounce: 1), .at(0, 0.51))])
        try low.run(seconds: 1)
        XCTAssertTrue(low.states[1].isAsleep)
    }

    // MARK: DYN-01

    func testStackOfTenStandsForTenSeconds() throws {
        let parts: [Part] = (0..<10).map { (.test(cube), .at(0, 0.5 + Double($0))) }
        var world = try RigidWorld.test([ground] + parts)
        try world.run(seconds: 10) { world, _ in
            for index in 1...10 {
                let drift = simd_distance(world.states[index].pose.position, [0, Double(index) - 0.5, 0])
                if drift >= 0.01 { XCTFail("Box \(index) drifted by \(drift)"); return }
            }
        }
        XCTAssertTrue(world.states.dropFirst().allSatisfy(\.isAsleep))
    }

    func testStackStandsWithoutSleepingAndWithOneIteration() throws {
        // A creeping floor keeps the stack from falling asleep.
        let parts: [Part] = (0..<10).map { (.test(cube), .at(0, 0.5 + Double($0))) }
        let slab: Part = (.test(.box([5, 0.5, 5]), mass: 0), .at(0, -0.5))
        for iterations in [1, 8] {
            var world = try RigidWorld.test([slab] + parts, iterations: iterations)
            for step in 1...1920 {
                world.move(0, to: PhysicsPose(position: [1e-5 * Double(step), -0.5, 0]))
                try world.step(1.0 / 192)
            }
            for index in 1...10 {
                XCTAssertFalse(world.states[index].isAsleep)
                let drift = world.states[index].pose.position - SIMD3(0.0192, Double(index) - 0.5, 0)
                XCTAssertLessThan(simd_length(drift), iterations == 1 ? 0.02 : 0.01, "\(iterations) iterations, box \(index)")
            }
        }
    }

    func testSlopeHoldsBelowTheFrictionAngleAndSlidesAboveIt() throws {
        for angle in [15.0, 25, 28, 32, 45] {
            let a = angle * .pi / 180, q = turned(a, [0, 0, 1]), friction = tan(30 * Double.pi / 180)
            var world = try RigidWorld.test([
                (.test(.box([100, 0.5, 5]), mass: 0, friction: friction), .at(0, 0, 0, turn: q)),
                (.test(.box([0.3, 0.2, 0.3]), friction: friction), PhysicsBodyState(pose: .init(position: q.act([0, 0.7, 0]), rotation: q)))])
            try world.run(seconds: 2)
            let slid = -simd_dot(world.states[1].pose.position, q.act([1, 0, 0]))
            let expected = max(0, 0.5 * 9.81 * (sin(a) - friction * cos(a)) * 4)
            XCTAssertEqual(slid, expected, accuracy: 0.001 + expected * 0.01, "\(angle) degrees")
        }
    }

    // MARK: DYN-02

    func testFastBodiesDoNotPassThinWalls() throws {
        let shapes: [TestShape] = [.sphere(0.1), .sphere(0.01), .box([0.1, 0.1, 0.1]), .box([0.5, 0.02, 0.02]), .box([0.01, 0.2, 0.2])]
        for shape in shapes {
            for wall in [0.0, 1000] {
                for (index, spin) in [SIMD3<Double>.zero, [30, 20, 50]].enumerated() {
                    for start in [3.0, 3.13, 3.37] {
                        for steps in [1, 8] {
                            var world = try RigidWorld.test([
                                (.test(.box([0.01, 2, 2]), mass: wall, bounce: 0.3), .at(0, 0)),
                                (.test(shape), .at(-start, 0.1, 0.2, turn: turned(0.4 * Double(index), [0.6, 0.8, 0]), velocity: [100, 0, 0], spin: spin))],
                                gravity: .zero)
                            var furthest = -10.0
                            try world.run(seconds: 0.25, dt: 1 / (24 * Double(steps))) { world, _ in
                                furthest = max(furthest, world.states[0].pose.local(world.states[1].pose.position).x)
                            }
                            XCTAssertLessThan(furthest, 0, "\(shape), wall \(wall) kg, spin \(spin), from \(start), \(steps) steps")
                            XCTAssertGreaterThan(furthest, -1, "It must reach the wall.")
                        }
                    }
                }
            }
        }
    }

    func testFastBodyStaysInACornerAndFastBodiesMeet() throws {
        // Two thin walls that meet: what the first one deflects, the second one must stop.
        var corner = try RigidWorld.test([
            (.test(.box([0.01, 4, 4]), mass: 0), .at(0, 0)), (.test(.box([4, 0.01, 4]), mass: 0), .at(0, 0)),
            (.test(.sphere(0.05), friction: 0, bounce: 0.8), .at(-2, 1, 0, velocity: [100, -45, 0]))], gravity: .zero)
        try corner.run(seconds: 0.5) { world, _ in
            let p = world.states[2].pose.position
            if p.x > 0, abs(p.y) < 4 { XCTFail("Passed the upright wall at \(p)") }
            if p.y < 0, p.x > -4 { XCTFail("Passed the floor at \(p)") }
        }
        // Head on at 200 m/s between two small balls: equal masses with full bounce trade speeds.
        var meeting = try RigidWorld.test([(.test(.sphere(0.05), bounce: 1), .at(-3.01, 0, velocity: [100, 0, 0])),
                                           (.test(.sphere(0.05), bounce: 1), .at(3, 0, velocity: [-100, 0, 0]))], gravity: .zero)
        try meeting.run(seconds: 0.1)
        XCTAssertEqual(meeting.states[0].velocity.x, -100, accuracy: 0.01)
        XCTAssertEqual(meeting.states[1].velocity.x, 100, accuracy: 0.01)
        XCTAssertLessThan(meeting.states[0].pose.position.x, meeting.states[1].pose.position.x)
    }

    /// A struck ball has to stop at the wall behind it although it lay still when the step began.
    func testStruckBodyDoesNotPassTheWallBehindIt() throws {
        for gap in [0.02, 0.1, 0.3] {
            for bounce in [0.0, 1] {
                var world = try RigidWorld.test([
                    (.test(.sphere(0.05), mass: 10, bounce: bounce), .at(-2, 0, velocity: [100, 0, 0])),
                    (.test(.sphere(0.02), mass: 0.1, bounce: bounce), .at(0, 0)),
                    (.test(.box([0.01, 1, 1]), mass: 0), .at(gap + 0.03, 0))], gravity: .zero)
                try world.run(seconds: 0.1) { world, _ in
                    if world.states[1].pose.position.x > gap + 0.03 { XCTFail("Gap \(gap), bounce \(bounce): \(world.states[1].pose.position)") }
                    if world.states[0].pose.position.x > gap + 0.03 { XCTFail("Striker, gap \(gap), bounce \(bounce): \(world.states[0].pose.position)") }
                }
            }
        }
    }

    /// Nothing may stop a fast body that only passes close by.
    func testFastBodyMissesWhatIsBesideItsWay() throws {
        var world = try RigidWorld.test([(.test(cube, mass: 0), .at(0, 0)), (.test(.sphere(0.1)), .at(-3, 0.65, 0, velocity: [100, 0, 0]))], gravity: .zero)
        try world.run(seconds: 0.1)
        XCTAssertEqual(world.states[1].velocity, [100, 0, 0])
        XCTAssertEqual(world.states[1].pose.position.x, -3 + 100 * (Double(19) / 192), accuracy: 0.6)
    }

    // MARK: DYN-03

    func testRestingGroupsSleepAndWakeWhenTouched() throws {
        var world = try RigidWorld.test([ground, (.test(cube), .at(0, 0.5)), (.test(cube), .at(0, 1.5)), (.test(cube), .at(10, 0.5)),
                                         (.test(.sphere(0.3)), .at(0, 25))])
        try world.run(seconds: 1.5)
        XCTAssertEqual(world.states.map(\.isAsleep), [false, true, true, true, false])
        XCTAssertEqual(world.states[1].velocity, .zero)
        var hasWoken = false
        try world.run(seconds: 1.5) { world, _ in hasWoken = hasWoken || !world.states[1].isAsleep && !world.states[2].isAsleep }
        XCTAssertTrue(hasWoken, "The whole stack wakes when the ball lands on it.")
        XCTAssertTrue(world.states[3].isAsleep, "A group further away sleeps on.")
    }

    func testBodiesMayStartAsleep() throws {
        // A row of blocks in mid air. Only the one that is hit, and what it touches, falls.
        var world = try RigidWorld.test([(.test(cube, asleep: true), .at(0, 5)), (.test(cube, asleep: true), .at(1, 5)), (.test(cube, asleep: true), .at(40, 5)),
                                         (.test(.sphere(0.2), mass: 5), .at(-3, 5, 0, velocity: [10, 1.2, 0]))])
        try world.run(seconds: 0.2)
        XCTAssertEqual(world.states[0].pose.position, [0, 5, 0])
        XCTAssertTrue(world.states[0].isAsleep)
        try world.run(seconds: 0.4)
        XCTAssertFalse(world.states[0].isAsleep)
        XCTAssertFalse(world.states[1].isAsleep)
        XCTAssertGreaterThan(world.states[1].velocity.x, 0.5)
        XCTAssertEqual(world.states[2].pose.position, [40, 5, 0])
    }

    func testSleepersWakeWhenTheirSupportLeavesAndDriftersNeverSleep() throws {
        var world = try RigidWorld.test([(.test(.box([1, 0.1, 1]), mass: 0), .at(0, 0)), (.test(cube), .at(0, 0.6))])
        try world.run(seconds: 1.5)
        XCTAssertTrue(world.states[1].isAsleep)
        for step in 1...96 {
            world.move(0, to: PhysicsPose(position: [0, -0.1 * Double(step), 0]))
            try world.step(1.0 / 192)
        }
        XCTAssertFalse(world.states[1].isAsleep)
        XCTAssertLessThan(world.states[1].pose.position.y, -0.5)
        var drift = try RigidWorld.test([(.test(cube), .at(0, 0, 0, velocity: [0.001, 0, 0]))], gravity: .zero)
        try drift.run(seconds: 3)
        XCTAssertEqual(drift.states[0].pose.position.x, 0.003, accuracy: 1e-9)
    }

    // MARK: DYN-04

    func testMovingObstaclesCarryTurnAndPush() throws {
        // Speeds up gently to 1 m/s: friction carries the box along.
        var belt = try RigidWorld.test([(.test(.box([3, 0.1, 1]), mass: 0), .at(0, 0)), (.test(cube), .at(0, 0.6))])
        func place(_ t: Double) -> Double { t < 1 ? t * t / 2 : t - 0.5 }
        for step in 1...384 {
            belt.move(0, to: PhysicsPose(position: [place(Double(step) / 192), 0, 0]))
            try belt.step(1.0 / 192)
        }
        XCTAssertEqual(belt.states[0].pose.position.x, 1.5, accuracy: 1e-12)
        XCTAssertEqual(belt.states[1].pose.position.x, 1.5, accuracy: 0.01)
        XCTAssertEqual(belt.states[1].velocity.x, 1, accuracy: 0.01)

        // A turntable takes a box near its middle around.
        var table = try RigidWorld.test([(.test(.box([2, 0.1, 2]), mass: 0), .at(0, 0)), (.test(.box([0.1, 0.1, 0.1])), .at(0.5, 0.2))])
        for step in 1...384 {
            table.move(0, to: PhysicsPose(rotation: turned(Double(step) / 192, [0, 1, 0])))
            try table.step(1.0 / 192)
        }
        let expected = turned(2, [0, 1, 0]).act([0.5, 0.2, 0])
        XCTAssertLessThan(simd_distance(table.states[1].pose.position, expected), 0.03)
        XCTAssertEqual(table.states[1].angularVelocity.y, 1, accuracy: 0.02)

        // A thin paddle at 100 m/s strikes a ball that lies still.
        var paddle = try RigidWorld.test([(.test(.box([0.01, 1, 1]), mass: 0), .at(-2, 0)), (.test(.sphere(0.05)), .at(0, 0))], gravity: .zero)
        for step in 1...12 {
            paddle.move(0, to: PhysicsPose(position: [-2 + 100 * Double(step) / 192, 0, 0]))
            try paddle.step(1.0 / 192)
            XCTAssertGreaterThan(paddle.states[1].pose.position.x, paddle.states[0].pose.position.x)
        }
        XCTAssertEqual(paddle.states[1].velocity.x, 100, accuracy: 0.5)
    }

    func testHeldBodyKeepsItsVelocityWhenReleased() throws {
        var world = try RigidWorld.test([(.test(cube, mass: 0), .at(0, 10))])
        let dt = 1.0 / 192
        for step in 1...96 {
            let t = Double(step) * dt
            world.move(0, to: PhysicsPose(position: [3 * t, 10, 0], rotation: turned(2 * t, [0, 0, 1])))
            try world.step(dt)
        }
        XCTAssertEqual(world.states[0].pose.position.x, 1.5, accuracy: 1e-12)
        world.release(0, inverseMass: 0.5)
        try world.run(seconds: 1)
        let state = world.states[0]
        XCTAssertEqual(state.velocity.x, 3, accuracy: 1e-9)
        XCTAssertEqual(state.angularVelocity.z, 2, accuracy: 1e-9)
        XCTAssertEqual(state.pose.position.x, 4.5, accuracy: 1e-9)
        XCTAssertEqual(state.pose.position.y, 10 - 9.81 / 2, accuracy: 1e-9)
        // Released bodies are no longer placed from outside.
        world.move(0, to: PhysicsPose())
        try world.step(dt)
        XCTAssertGreaterThan(world.states[0].pose.position.x, 4)
    }

    // MARK: Hard cases

    func testHeavyOnLightAndOverlappingStartStayCalm() throws {
        var heavy = try RigidWorld.test([ground, (.test(cube, mass: 1), .at(0, 0.5)), (.test(cube, mass: 100), .at(0, 1.5))])
        try heavy.run(seconds: 5)
        XCTAssertEqual(heavy.states[1].pose.position.y, 0.5, accuracy: 0.01)
        XCTAssertEqual(heavy.states[2].pose.position.y, 1.5, accuracy: 0.01)

        var overlap = try RigidWorld.test([ground, (.test(cube), .at(0, 0.5)), (.test(cube), .at(0.1, 0.6, 0.1))])
        var fastest = 0.0
        try overlap.run(seconds: 4) { world, _ in fastest = max(fastest, simd_length(world.states[2].velocity)) }
        XCTAssertLessThan(fastest, 8, "Bodies that start inside each other part without a burst.")
        XCTAssertGreaterThan(min(overlap.states[1].pose.position.y, overlap.states[2].pose.position.y), 0.49)
    }

    func testGroupsDecideWhatCollides() throws {
        var world = try RigidWorld.test([(.test(.floor, mass: 0, groups: 0b01), .at(0, 0)), (.test(cube, groups: 0b11), .at(0, 1)), (.test(cube, groups: 0b10), .at(5, 1))])
        try world.run(seconds: 1)
        XCTAssertEqual(world.states[1].pose.position.y, 0.5, accuracy: 0.001)
        XCTAssertLessThan(world.states[2].pose.position.y, -3)
    }

    private func pile(_ count: Int) -> [Part] {
        var parts: [Part] = [ground]
        for i in 0..<count {
            let layer = Double(i / 16), x = Double(i % 4) * 0.9 + 0.1 * Double((i / 16) % 3), z = Double(i / 4 % 4) * 0.9
            let shape: TestShape = i % 5 == 0 ? .sphere(0.25) : .box([0.25, 0.25, 0.25])
            parts.append((.test(shape, mass: 1 + Double(i % 7), bounce: 0.1), .at(x, 0.5 + layer * 0.9, z, turn: turned(Double(i) * 0.3, [0.6, 0, 0.8]))))
        }
        return parts
    }

    func testPileIsTheSameOnEveryRunAndLosesEnergy() throws {
        var first = try RigidWorld.test(pile(120)), second = try RigidWorld.test(pile(120))
        let start = first.energy
        var energy = start
        for step in 1...600 {
            try first.step(1.0 / 192)
            try second.step(1.0 / 192)
            if step % 24 == 0 {
                XCTAssertEqual(first.states, second.states, "Step \(step)")
                XCTAssertLessThan(first.energy, energy + 0.002 * abs(start))
                energy = first.energy
            }
        }
        XCTAssertGreaterThan(first.states.dropFirst().map(\.pose.position.y).min() ?? 0, 0.2, "Nothing sinks into the floor.")
    }

    /// A quarter of a second of the DYN-05 scene. The time limit itself is measured with an optimized build.
    func testPileOf500StepsWithoutLosingAnything() throws {
        var world = try RigidWorld.test(pile(500))
        try world.run(seconds: 0.25)
        XCTAssertTrue(world.states.allSatisfy { $0.pose.isFinite && $0.pose.position.y > -0.01 })
    }

    // MARK: Failures

    func testBadInputGivesAMessageInsteadOfACrash() throws {
        func assertFails(_ body: PhysicsBody, _ state: PhysicsBodyState, _ text: String, line: UInt = #line) {
            XCTAssertThrowsError(try RigidWorld.test([(body, state)]), line: line) { error in
                XCTAssertTrue(error is SimulationCacheError, line: line)
                XCTAssertTrue(error.localizedDescription.contains(text), error.localizedDescription, line: line)
            }
            XCTAssertNotNil(RigidWorld.problem(with: body, state), line: line)
        }
        var body = PhysicsBody.test(cube)
        body.inverseMass = .nan
        assertFails(body, .at(0, 0), "mass")
        body.inverseMass = -1
        assertFails(body, .at(0, 0), "mass")
        assertFails(.test(cube, friction: .infinity), .at(0, 0), "friction")
        assertFails(.test(cube), .at(.nan, 0), "place")
        assertFails(.test(cube), .at(0, 0, velocity: [0, .infinity, 0]), "speed")
        assertFails(.test(.floor), .at(0, 0), "exact surface")
        assertFails(.test(.box(.zero)), .at(0, 0), "no volume")
        XCTAssertNil(RigidWorld.problem(with: .test(cube), .at(0, 0)))
        XCTAssertThrowsError(try RigidWorld(bodies: [.test(cube)], states: [], joints: [], gravity: .zero, wind: .zero, iterations: 8))
        XCTAssertThrowsError(try RigidWorld.test([ground], iterations: 0))
        XCTAssertThrowsError(try RigidWorld.test([ground], gravity: [.nan, 0, 0]))

        var world = try RigidWorld.test([ground, (.test(cube), .at(0, 5))])
        for dt in [0, -1, .nan, .infinity] { XCTAssertThrowsError(try world.step(dt)) }
        // Wrong numbers of bodies and shapes that cannot move are left alone.
        world.move(7, to: PhysicsPose())
        world.release(-1, inverseMass: 1)
        world.release(0, inverseMass: 1)
        try world.step(0.01)
        XCTAssertEqual(world.states[0].pose, ground.1.pose)
        world.move(0, to: PhysicsPose(position: [.nan, 0, 0]))
        let before = world.states
        XCTAssertThrowsError(try world.step(0.01))
        XCTAssertEqual(world.failedBody, 0)
        XCTAssertEqual(world.states, before)
        var empty = try RigidWorld.test([])
        try empty.step(0.01)
    }

    func testExtremeNumbersStayFinite() throws {
        var world = try RigidWorld.test([ground, (.test(cube, mass: 1e9), .at(0, 2, 0, velocity: [1e5, -1e5, 0], spin: [1e4, 0, 1e4])),
                                         (.test(.box([1e-4, 1e-4, 1e-4]), mass: 1e-4), .at(0.4, 0.3)), (.test(.box([1e4, 1e-3, 1e-3])), .at(0, 9))])
        try world.run(seconds: 0.5, dt: 1.0 / 24)
        XCTAssertTrue(world.states.allSatisfy { $0.pose.isFinite && $0.pose.position.y > -1 })
    }

    func testCancelling() async throws {
        let parts = pile(20)
        let task = Task.detached { () -> Bool in
            while !Task.isCancelled { await Task.yield() }
            var world = try RigidWorld.test(parts)
            do { try world.step(0.01) } catch is CancellationError { return true }
            return false
        }
        task.cancel()
        let isCancelled = try await task.value
        XCTAssertTrue(isCancelled)
    }
}
