import Foundation
import simd
import XCTest
import PolyCore
@testable import PolyEvaluation

/// Joints against closed formulas and the JNT requirements, with exact stand-in shapes.
final class PhysicsJointTests: XCTestCase {
    private typealias Part = (PhysicsBody, PhysicsBodyState)
    /// Turns the joint axis, X, to Z and to Y.
    private let alongZ = simd_quatd(angle: -.pi / 2, axis: [0, 1, 0])
    private let alongY = simd_quatd(angle: .pi / 2, axis: [0, 0, 1])
    private let still = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)

    private func pose(_ x: Double, _ y: Double, _ z: Double = 0, _ rotation: simd_quatd? = nil) -> PhysicsPose {
        PhysicsPose(position: [x, y, z], rotation: rotation ?? still)
    }

    private func joint(_ kind: PhysicsJoint.Kind, _ first: Int, _ second: Int?, _ a: PhysicsPose, _ b: PhysicsPose,
                       _ edit: (inout PhysicsJoint) -> Void = { _ in }) -> RigidJoint {
        var settings = PhysicsJoint(name: "Test", kind: kind, first: ObjectID())
        edit(&settings)
        return RigidJoint(settings: settings, first: first, second: second, frameA: a, frameB: b)
    }

    private func joint(_ kind: PhysicsJoint.Kind, _ first: Int, _ a: PhysicsPose, _ b: PhysicsPose,
                       _ edit: (inout PhysicsJoint) -> Void = { _ in }) -> RigidJoint { joint(kind, first, nil, a, b, edit) }

    private func anchors(_ world: RigidWorld, _ joint: RigidJoint) -> (PhysicsPose, PhysicsPose) {
        (world.states[joint.first].pose.placing(joint.frameA), joint.second.map { world.states[$0].pose.placing(joint.frameB) } ?? joint.frameB)
    }

    // MARK: JNT-01

    /// Ten links of 0.4 m that hang from one end and swing down from level.
    func testChainsOfTenLinksHoldTogether() throws {
        for kind in [PhysicsJoint.Kind.fixed, .hinge, .ball, .distance] {
            for last in [1.0, 100] where kind != .fixed || last == 1 {
                let gap = kind == .distance ? 0.05 : 0
                var parts = [Part](), joints = [RigidJoint]()
                for i in 0..<10 {
                    parts.append((.test(.box([0.2, 0.05, 0.05]), mass: i == 9 ? last : 1), .at(0.2 + 0.4 * Double(i), 0)))
                    joints.append(joint(kind, i, i > 0 ? i - 1 : nil, pose(gap - 0.2, 0, 0, alongZ), pose(i > 0 ? 0.2 - gap : -gap, 0, 0, alongZ)))
                }
                var world = try RigidWorld.test(parts, joints: joints)
                let energy = world.energy
                var worst = 0.0, highest = energy
                try world.run(seconds: 5) { world, _ in
                    highest = max(highest, world.energy)
                    for item in joints {
                        let (a, b) = self.anchors(world, item)
                        worst = max(worst, abs(simd_distance(a.position, b.position) - 2 * gap))
                    }
                }
                XCTAssertLessThan(worst, 0.04, "\(kind), last link \(last) kg: 1 % of 4 m")
                XCTAssertLessThan(highest, energy + 0.01, "\(kind) gained energy")
                if kind == .fixed {
                    XCTAssertLessThan(simd_distance(world.states[9].pose.position, [3.8, 0, 0]), 0.08, "Fixed links make a beam.")
                }
            }
        }
    }

    func testHingePendulumPeriod() throws {
        let half = SIMD3<Double>(0.05, 0.5, 0.05), amplitude = 0.05
        let q = simd_quatd(angle: amplitude, axis: [0, 0, 1])
        let start = PhysicsBodyState(pose: .init(position: q.act([0, -0.5, 0]), rotation: q))
        var world = try RigidWorld.test([(.test(.box(half)), start)], joints: [joint(.hinge, 0, pose(0, 0.5, 0, alongZ), pose(0, 0, 0, alongZ))])
        // Compound pendulum with the first correction for the size of the swing.
        let inertia = (half.x * half.x + half.y * half.y) / 3 + 0.25
        let period = 2 * .pi * (inertia / (9.81 * 0.5)).squareRoot() * (1 + amplitude * amplitude / 16)
        var crossings = [Double](), last = start.pose.position.x, widest = 0.0
        try world.run(seconds: 10) { world, time in
            let x = world.states[0].pose.position.x
            if last < 0, x >= 0 { crossings.append(time - x / (x - last) / 192) }
            last = x
            if time > 8 { widest = max(widest, abs(x)) }
        }
        XCTAssertEqual((crossings.last! - crossings.first!) / Double(crossings.count - 1), period, accuracy: period * 0.001)
        XCTAssertEqual(widest, abs(start.pose.position.x), accuracy: 0.0005, "It keeps swinging.")
        XCTAssertEqual(world.states[0].pose.position.z, 0, accuracy: 1e-9)
    }

    func testBallAndSliderAndFixedLeaveOnlyTheirOwnFreedom() throws {
        let spin = SIMD3<Double>(1, 2, 3), box = TestShape.box([0.2, 0.1, 0.1])
        // About its centre a ball joint does not touch the spin of a cube.
        var ball = try RigidWorld.test([(.test(.box([0.1, 0.1, 0.1])), .at(0, 0, 0, spin: spin))], joints: [joint(.ball, 0, pose(0, 0), pose(0, 0))])
        try ball.run(seconds: 1)
        XCTAssertLessThan(simd_distance(ball.states[0].angularVelocity, spin), 1e-6)
        XCTAssertLessThan(simd_length(ball.states[0].pose.position), 1e-4)
        // A frictionless slide on an axis of 30 degrees.
        let axis = simd_quatd(angle: -.pi / 6, axis: [0, 0, 1])
        var slider = try RigidWorld.test([(.test(box), .at(0, 0, 0, spin: spin))], joints: [joint(.slider, 0, pose(0.1, 0, 0, axis), pose(0.1, 0, 0, axis))])
        try slider.run(seconds: 1)
        let moved = slider.states[0].pose.position
        XCTAssertEqual(simd_dot(moved, axis.act([1, 0, 0])), 9.81 * 0.5 / 2, accuracy: 0.02)
        XCTAssertLessThan(simd_length(simd_cross(moved, axis.act([1, 0, 0]))), 1e-3)
        XCTAssertLessThan(simd_length(RigidMath.turn(slider.states[0].pose.rotation)), 1e-3)
        var fixed = try RigidWorld.test([(.test(box), .at(0, 0)), (.test(box), .at(0.5, 0, 0, velocity: [0, 4, 0]))],
                                        joints: [joint(.fixed, 0, 1, pose(0.25, 0), pose(-0.25, 0))], gravity: .zero)
        try fixed.run(seconds: 2)
        let relative = fixed.states[1].pose.relative(to: fixed.states[0].pose)
        XCTAssertLessThan(simd_distance(relative.position, [0.5, 0, 0]), 1e-3)
        XCTAssertLessThan(simd_length(RigidMath.turn(relative.rotation)), 1e-3)
        let sum = fixed.states[0].velocity + fixed.states[1].velocity
        XCTAssertLessThan(simd_distance(sum, [0, 4, 0]), 1e-9, "Momentum")
    }

    func testSpringFrequencyRestLengthAndDamping() throws {
        for iterations in [1, 8] {
            var world = try RigidWorld.test([(.test(.box([0.1, 0.1, 0.1]), mass: 2), .at(0, -1.2))],
                joints: [joint(.spring, 0, pose(0, 0), pose(0, 0)) { $0.springStiffness = 200; $0.springDamping = 0 }], iterations: iterations)
            let middle = -1.2 - 2 * 9.81 / 200, period = 2 * Double.pi * (2.0 / 200).squareRoot()
            var crossings = [Double](), last = -1.2, lowest = 0.0
            try world.run(seconds: 4) { world, time in
                let y = world.states[0].pose.position.y
                lowest = min(lowest, y)
                if last > middle, y <= middle { crossings.append(time - (middle - y) / (last - y) / 192) }
                last = y
            }
            XCTAssertEqual((crossings.last! - crossings.first!) / Double(crossings.count - 1), period, accuracy: period * 0.002)
            XCTAssertEqual(lowest, 2 * middle + 1.2, accuracy: iterations == 1 ? 0.01 : 0.002)
            XCTAssertGreaterThanOrEqual(lowest, 2 * middle + 1.2 - 1e-6, "Never further than the start allows.")
        }
        // Critical damping: 2 * sqrt(k m). It settles at m g / k and falls asleep.
        var damped = try RigidWorld.test([(.test(.box([0.1, 0.1, 0.1]), mass: 2), .at(0, -1.2))],
            joints: [joint(.spring, 0, pose(0, 0), pose(0, 0)) { $0.springStiffness = 200; $0.springDamping = 40 }])
        try damped.run(seconds: 4)
        XCTAssertEqual(damped.states[0].pose.position.y, -1.2 - 2 * 9.81 / 200, accuracy: 0.001)
        XCTAssertTrue(damped.states[0].isAsleep)
        // Both ends at one place: it pulls back from every side. No stiffness and no damping: nothing.
        var centred = try RigidWorld.test([(.test(.sphere(0.1)), .at(0, 0))], joints: [joint(.spring, 0, pose(0, 0), pose(0, 0)) { $0.springDamping = 20 }])
        try centred.run(seconds: 4)
        XCTAssertLessThan(simd_distance(centred.states[0].pose.position, [0, -9.81 / 100, 0]), 0.001)
        var loose = try RigidWorld.test([(.test(.sphere(0.1)), .at(0, 0))],
                                        joints: [joint(.spring, 0, pose(0, 0), pose(0, 0)) { $0.springStiffness = 0; $0.springDamping = 0 }])
        try loose.run(seconds: 1)
        XCTAssertEqual(loose.states[0].pose.position.y, -9.81 / 2, accuracy: 0.02)
    }

    // MARK: JNT-02

    func testHingeMotorReachesItsSpeedWithItsTorque() throws {
        let inertia = (0.25 + 0.01) / 3
        var world = try RigidWorld.test([(.test(.box([0.5, 0.1, 0.1])), .at(0, 0))],
            joints: [joint(.hinge, 0, pose(0, 0, 0, alongZ), pose(0, 0, 0, alongZ)) { $0.motorSpeed = 3; $0.motorStrength = 0.05 }], gravity: .zero)
        try world.run(seconds: 1)
        XCTAssertEqual(world.states[0].angularVelocity.z, 0.05 / inertia, accuracy: 1e-3)
        try world.run(seconds: 9)
        XCTAssertEqual(world.states[0].angularVelocity.z, 3, accuracy: 1e-6)
        XCTAssertFalse(world.states[0].isAsleep)
    }

    func testMotorTurnsTheFirstObjectAgainstTheSecond() throws {
        let box = TestShape.box([0.3, 0.1, 0.1])
        var world = try RigidWorld.test([(.test(box), .at(0, 0)), (.test(box), .at(0, 0, 0.3))],
            joints: [joint(.hinge, 0, 1, pose(0, 0, 0.15, alongZ), pose(0, 0, -0.15, alongZ)) { $0.motorSpeed = 2 }], gravity: .zero)
        try world.run(seconds: 1)
        XCTAssertEqual(world.states[0].angularVelocity.z - world.states[1].angularVelocity.z, 2, accuracy: 1e-6)
        XCTAssertEqual(world.states[0].angularVelocity.z, 1, accuracy: 1e-6)
    }

    func testSliderMotorLiftsUnlessItIsTooWeak() throws {
        for (strength, speed) in [(20.0, 0.5), (5, nil)] as [(Double, Double?)] {
            var world = try RigidWorld.test([(.test(.box([0.2, 0.1, 0.1])), .at(0, 0))],
                joints: [joint(.slider, 0, pose(0.1, 0, 0, alongY), pose(0.1, 0, 0, alongY)) { $0.motorSpeed = 0.5; $0.motorStrength = strength }])
            try world.run(seconds: 1)
            if let speed {
                XCTAssertEqual(world.states[0].velocity.y, speed, accuracy: 1e-3)
            } else {
                XCTAssertEqual(world.states[0].velocity.y, strength - 9.81, accuracy: 0.02)
            }
        }
    }

    func testHingeLimitsHoldAgainstTheMotorEvenAtHalfATurn() throws {
        for limit in [0.5, 2.0, .pi] {
            for direction in [1.0, -1] {
                var world = try RigidWorld.test([(.test(.box([0.5, 0.1, 0.1])), .at(0, 0))],
                    joints: [joint(.hinge, 0, pose(0, 0, 0, alongZ), pose(0, 0, 0, alongZ)) {
                        $0.motorSpeed = 3 * direction
                        $0.lowerLimit = -limit
                        $0.upperLimit = limit
                    }], gravity: .zero)
                var turned = 0.0
                try world.run(seconds: 4) { world, _ in turned += world.states[0].angularVelocity.z / 192 }
                XCTAssertEqual(turned, limit * direction, accuracy: 0.02)
                XCTAssertEqual(world.states[0].angularVelocity.z, 0, accuracy: 1e-6)
            }
        }
    }

    func testSliderBallAndDistanceLimits() throws {
        var slider = try RigidWorld.test([(.test(.box([0.2, 0.1, 0.1])), .at(0, 0, 0, velocity: [0, 5, 0]))],
            joints: [joint(.slider, 0, pose(0.1, 0, 0, alongY), pose(0.1, 0, 0, alongY)) { $0.lowerLimit = -0.5; $0.upperLimit = 0.25 }])
        var range = (0.0, 0.0)
        try slider.run(seconds: 3) { world, _ in
            let y = world.states[0].pose.position.y
            range = (min(range.0, y), max(range.1, y))
        }
        XCTAssertEqual(range.0, -0.5, accuracy: 0.005)
        XCTAssertEqual(range.1, 0.25, accuracy: 0.005)
        XCTAssertEqual(slider.states[0].pose.position.y, -0.5, accuracy: 0.001)

        let down = simd_quatd(angle: -.pi / 2, axis: [0, 0, 1])
        var ball = try RigidWorld.test([(.test(.box([0.05, 0.5, 0.05])), .at(0, -0.5, 0, velocity: [4, 0, 1], spin: [-2, 0, 8]))],
                                       joints: [joint(.ball, 0, pose(0, 0.5, 0, down), pose(0, 0, 0, down)) { $0.upperLimit = 0.5 }])
        var widest = 0.0
        try ball.run(seconds: 3) { world, _ in widest = max(widest, acos(simd_clamp(-world.states[0].pose.rotation.act([0, -1, 0]).y, -1, 1))) }
        XCTAssertEqual(widest, 0.5, accuracy: 0.01)

        // A rope: free inside its length, and never longer.
        var rope = try RigidWorld.test([(.test(.sphere(0.1)), .at(0.5, 0))],
                                       joints: [joint(.distance, 0, pose(0, 0), pose(0, 0)) { $0.lowerLimit = 0; $0.upperLimit = 1 }])
        var longest = 0.0
        try rope.run(seconds: 0.3)
        XCTAssertEqual(rope.states[0].pose.position.y, -9.81 * 0.045, accuracy: 0.01)
        try rope.run(seconds: 4) { world, _ in longest = max(longest, simd_length(world.states[0].pose.position)) }
        XCTAssertEqual(longest, 1, accuracy: 0.002)
        // Without limits a distance joint keeps the length it starts with.
        var rod = try RigidWorld.test([(.test(.sphere(0.1)), .at(0.5, 0))], joints: [joint(.distance, 0, pose(0, 0), pose(0, 0))])
        try rod.run(seconds: 2) { world, _ in XCTAssertEqual(simd_length(world.states[0].pose.position), 0.5, accuracy: 0.001) }
    }

    // MARK: JNT-03

    func testJointBreaksOnlyAboveItsForce() throws {
        // 10 kg hang with 98.1 N.
        for (force, breaks) in [(97.0, true), (99.5, false)] {
            for kind in PhysicsJoint.Kind.allCases {
                let item = joint(kind, 0, pose(0, 0.1, 0, alongZ), pose(0, 0.1, 0, alongZ)) {
                    // A spring first swings past the weight: with this damping by a seventh.
                    $0.breakForce = kind == .spring && !breaks ? 115 : force
                    $0.springStiffness = 1e4
                    $0.springDamping = 632
                    $0.lowerLimit = kind == .slider ? 0 : nil
                }
                // A slider with its axis level carries the weight across the axis.
                var world = try RigidWorld.test([(.test(.box([0.1, 0.1, 0.1]), mass: 10), .at(0, 0))], joints: [item])
                try world.run(seconds: 2)
                XCTAssertEqual(world.brokenJoints, breaks ? [item.settings.id] : [], "\(kind) \(force)")
                if breaks { XCTAssertLessThan(world.states[0].pose.position.y, -5) } else { XCTAssertGreaterThan(world.states[0].pose.position.y, -0.02) }
            }
        }
    }

    func testBrokenPartsCollideOnceTheyAreClear() throws {
        // The two boxes are drawn 10 cm into each other.
        let box = TestShape.box([0.5, 0.5, 0.5])
        var world = try RigidWorld.test([(.test(box, mass: 0), .at(0, 0)), (.test(box, mass: 10), .at(0, -0.9))],
                                        joints: [joint(.fixed, 1, 0, pose(0, 0.45), pose(0, -0.45)) { $0.breakForce = 50 }])
        var fastest = 0.0
        try world.run(seconds: 0.1) { world, _ in fastest = max(fastest, simd_length(world.states[1].velocity)) }
        XCTAssertEqual(world.brokenJoints.count, 1)
        XCTAssertLessThan(fastest, 1.1, "They must not burst apart.")
        // Thrown back up after they were clear, the lower box hits the upper one again.
        var again = try RigidWorld.test([(.test(box, mass: 0), .at(0, 0)), (.test(box, mass: 10), .at(0, -0.9)), (.test(.floor, mass: 0, bounce: 1), .at(0, -2))],
                                        joints: [joint(.fixed, 1, 0, pose(0, 0.45), pose(0, -0.45)) { $0.breakForce = 50 }], gravity: [0, -9.81, 0])
        var highest = -2.0
        try again.run(seconds: 2) { world, time in if time > 0.5 { highest = max(highest, world.states[1].pose.position.y) } }
        XCTAssertLessThan(highest, -0.9)
        XCTAssertGreaterThan(highest, -1.2)
    }

    // MARK: JNT-04

    func testJoinedBodiesCollideOnlyWhenAsked() throws {
        let box = TestShape.box([0.5, 0.1, 0.1])
        for collide in [false, true] {
            // Two bars on a slack rope, one thrown at the other.
            var world = try RigidWorld.test([(.test(box), .at(0, 0)), (.test(box), .at(0, 0.25, 0, velocity: [0, -1, 0]))],
                joints: [joint(.distance, 0, 1, pose(0, 0), pose(0, 0)) {
                    $0.connectedCollide = collide
                    $0.lowerLimit = 0
                    $0.upperLimit = 1
                }], gravity: .zero)
            try world.run(seconds: 0.5)
            let distance = world.states[1].pose.position.y - world.states[0].pose.position.y
            if collide { XCTAssertGreaterThan(distance, 0.199) } else { XCTAssertEqual(distance, -0.25, accuracy: 0.01) }
        }
    }

    // MARK: With other things

    func testJointsFollowMovingObjectsAndWakeSleepers() throws {
        let box = TestShape.box([0.1, 0.1, 0.1])
        var world = try RigidWorld.test([(.test(box, mass: 0), .at(0, 0)), (.test(box, asleep: true), .at(0, -0.5))],
                                        joints: [joint(.ball, 1, 0, pose(0, 0.5), pose(0, 0))])
        try world.run(seconds: 0.5)
        XCTAssertTrue(world.states[1].isAsleep)
        for step in 1...384 {
            let t = Double(step) / 192
            world.move(0, to: pose(t < 1 ? t * t / 2 : t - 0.5, 0))
            try world.step(1.0 / 192)
            let (a, b) = anchors(world, joint(.ball, 1, 0, pose(0, 0.5), pose(0, 0)))
            XCTAssertLessThan(simd_distance(a.position, b.position), 0.002)
        }
        XCTAssertFalse(world.states[1].isAsleep)
        XCTAssertEqual(world.states[1].pose.position.x, 1.5, accuracy: 0.6)
    }

    func testJointsRepeatExactly() throws {
        func run() throws -> [PhysicsBodyState] {
            var parts: [Part] = [(.test(.floor, mass: 0), .at(0, -1.5))], joints = [RigidJoint]()
            for i in 1...12 {
                parts.append((.test(.box([0.2, 0.05, 0.05]), mass: Double(i)), .at(0.4 * Double(i), 0)))
                joints.append(joint(i % 2 == 0 ? .ball : .hinge, i, i > 1 ? i - 1 : nil, pose(-0.2, 0), pose(i > 1 ? 0.2 : 0.2, 0)) { $0.upperLimit = 1 })
            }
            var world = try RigidWorld.test(parts, joints: joints)
            try world.run(seconds: 3)
            return world.states
        }
        XCTAssertEqual(try run(), try run())
    }

    // MARK: Failures

    func testBadJointsNameThemselves() {
        let box: Part = (.test(.box([0.1, 0.1, 0.1])), .at(0, 0))
        let bad: [RigidJoint] = [
            joint(.hinge, 0, 0, pose(0, 0), pose(0, 0)), joint(.hinge, 5, pose(0, 0), pose(0, 0)), joint(.hinge, 0, 9, pose(0, 0), pose(0, 0)),
            joint(.ball, 0, pose(.nan, 0), pose(0, 0)), joint(.hinge, 0, pose(0, 0), pose(0, 0)) { $0.lowerLimit = 1; $0.upperLimit = 0 },
            joint(.hinge, 0, pose(0, 0), pose(0, 0)) { $0.motorSpeed = .infinity }, joint(.spring, 0, pose(0, 0), pose(0, 0)) { $0.springStiffness = -1 },
            joint(.fixed, 0, pose(0, 0), pose(0, 0)) { $0.breakForce = -5 },
        ]
        for item in bad {
            XCTAssertThrowsError(try RigidWorld.test([box], joints: [item])) { XCTAssertTrue($0.localizedDescription.contains("‘Test’"), "\($0)") }
        }
        // A joint that is switched off, and one between two bodies that cannot move, do nothing.
        XCTAssertNoThrow(try {
            var world = try RigidWorld.test([box, (.test(.box([1, 1, 1]), mass: 0), .at(0, 9)), (.test(.box([1, 1, 1]), mass: 0), .at(3, 9))],
                joints: [self.joint(.fixed, 0, self.pose(0, 0), self.pose(0, 0)) { $0.isEnabled = false }, self.joint(.fixed, 1, 2, self.pose(0, 0), self.pose(0, 0))])
            try world.run(seconds: 0.5)
            XCTAssertLessThan(world.states[0].pose.position.y, -1)
            XCTAssertEqual(world.states[1].pose.position, [0, 9, 0])
        }())
    }

    func testFarAndExtremeJointsStayFinite() throws {
        let box = TestShape.box([0.1, 0.1, 0.1])
        for kind in PhysicsJoint.Kind.allCases {
            var world = try RigidWorld.test([(.test(box, mass: 1e-4), .at(0, 0)), (.test(box, mass: 1e9), .at(50, 0, 0, turn: alongZ))],
                joints: [joint(kind, 0, 1, pose(0, 3), pose(0, -3, 0, alongY)) {
                    $0.springStiffness = 1e12
                    $0.springDamping = 1e12
                    $0.motorSpeed = 1e4
                    $0.motorStrength = 1e12
                }])
            try world.run(seconds: 1, dt: 1.0 / 24)
            XCTAssertTrue(world.states.allSatisfy(\.pose.isFinite), "\(kind)")
        }
    }
}
