import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

final class ObjectRuleSolverTests: XCTestCase {
    private typealias Solver = ObjectRuleSolver
    private typealias Pull = ObjectRuleSolver.Pull

    private func assertClose(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ note: String = "", within: Double = 1e-9, line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), within, "\(a) is not \(b). \(note)", line: line)
    }

    func testRodRopeAndBumper() {
        for (way, near, far) in [(DistanceRule.Way.rod, 2.0, 2.0), (.rope, 1, 2), (.bumper, 2, 5)] {
            let pull = Pull(target: .zero, rule: .init(way: way, length: 2))
            assertClose(Solver.place([1, 0, 0], [pull]).place, [near, 0, 0], way.rawValue)
            assertClose(Solver.place([5, 0, 0], [pull]).place, [far, 0, 0], way.rawValue)
        }
        assertClose(Solver.place(.zero, [Pull(target: .zero, rule: .init(length: 2))]).place, [0, 2, 0], "In the same place it goes up.")
        assertClose(Solver.place([4, 0, 0], [Pull(target: .zero, rule: .init(length: 2), influence: 0.5)]).place, [3, 0, 0])
    }

    /// A crank of 0.5 m turns, and a rod of 2 m moves the piston in its cylinder.
    func testAPistonFollowsItsCrank() {
        func piston(_ start: SIMD3<Double>, _ pin: SIMD3<Double>) -> (place: SIMD3<Double>, miss: Double) {
            Solver.place(start, [Pull(target: pin, rule: .init(length: 2), slide: [0, 1, 0])])
        }
        for degrees in stride(from: 0.0, through: 360, by: 15) {
            let angle = degrees * .pi / 180, pin = SIMD3(0.5 * cos(angle), 0.5 * sin(angle), 0), made = piston([0, 3, 0], pin)
            assertClose(made.place, [0, 0.5 * sin(angle) + (4 - pow(0.5 * cos(angle), 2)).squareRoot(), 0], "\(degrees)°")
            XCTAssertEqual(made.miss, 0, accuracy: 1e-12)
        }
        let out = piston([0, 3, 0], [5, 1, 0])
        assertClose(out.place, [0, 1, 0], "Out of reach, it stops at the closest point.")
        XCTAssertEqual(out.miss, 3, accuracy: 1e-12)
        assertClose(piston([0, -3, 0], .zero).place, [0, -2, 0], "It stays on its side.")
    }

    func testTwoRodsMeet() {
        let pulls = [Pull(target: [-3, 0, 0], rule: .init(length: 5)), Pull(target: [3, 0, 0], rule: .init(length: 5))]
        for order in [pulls, pulls.reversed()] {
            let made = Solver.place([1, 1, 0], order)
            assertClose(made.place, [0, 4, 0], within: 1e-7)
            XCTAssertLessThan(made.miss, 1e-7)
        }
    }

    /// Two rods that are too short together: the object stands in the middle, says how far off it is, and moves as calmly as its targets.
    func testRodsMeetFromTheMiddleOfTheirLine() {
        let pulls = [Pull(target: [-3, 0, 0], rule: .init(length: 5)), Pull(target: [3, 0, 0], rule: .init(length: 5))]
        for x in [0, 1, -2.5] {
            let found = Solver.place([x, 0, 0], pulls)
            assertClose(found.place, [0, 4, 0], "from \(x)", within: 1e-6)
            XCTAssertEqual(found.miss, 0, accuracy: 1e-6)
        }
        // Too short to meet: the middle is the best place, so nothing steps aside.
        let short = pulls.map { Pull(target: $0.target, rule: .init(length: 1)) }
        assertClose(Solver.place(.zero, short).place, .zero)
    }

    func testTwoRodsThatCannotBothBeRightStayCalm() {
        func pulls(_ x: Double) -> [Pull] { [Pull(target: [-3, 0, 0], rule: .init(length: 1)), Pull(target: [x, 0, 0], rule: .init(length: 1))] }
        let made = Solver.place([0.5, 1, 0], pulls(3))
        assertClose(made.place, .zero, within: 1e-6)
        XCTAssertEqual(made.miss, 2, accuracy: 1e-6)
        assertClose(Solver.place([0.5, 1, 0], pulls(3).reversed()).place, made.place, "The order makes no difference.", within: 1e-6)
        // From too far apart to close enough, over the point where the rods just meet.
        var last = Solver.place([0.5, 1, 0], pulls(3)).place, largest = 0.0
        for step in 1...600 {
            let place = Solver.place([0.5, 1, 0], pulls(3 - Double(step) * 0.005)).place
            if abs(3 - Double(step) * 0.005 + 1) > 0.05 { largest = max(largest, simd_distance(place, last)) }
            last = place
        }
        XCTAssertLessThan(largest, 0.02)
    }

    func testARuleFadesOutWithoutAJump() {
        let base = SIMD3<Double>(1, 1, 0)
        func place(_ influence: Double) -> SIMD3<Double> {
            Solver.place(base, [Pull(target: [-3, 0, 0], rule: .init(length: 5)), Pull(target: [3, 0, 0], rule: .init(length: 5), influence: influence)]).place
        }
        assertClose(place(1e-9), place(0), within: 1e-7)
        assertClose(place(1 - 1e-9), place(1), within: 1e-7)
        var last = place(0)
        for step in 1...200 {
            let next = place(Double(step) / 200)
            XCTAssertLessThan(simd_distance(next, last), 0.05)
            last = next
        }
    }

    func testRestingBlockingAndRiding() {
        let low = SIMD3<Double>(1, 0.2, 3), high = SIMD3<Double>(1, 2, 3)
        assertClose(Solver.place(high, on: 0.5, .init(way: .rest, gap: 0.1)), [1, 0.6, 3])
        assertClose(Solver.place(low, on: 0.5, .init(way: .neverThrough)), [1, 0.5, 3])
        assertClose(Solver.place(high, on: 0.5, .init(way: .neverThrough)), high)
        assertClose(Solver.place(low, on: 0.5, .init(way: .ride)), [1, 0.7, 3], "A lifted foot stays lifted above the hill.")
        assertClose(Solver.place(low, on: -0.5, .init(way: .ride, level: 0.2)), [1, -0.5, 3], "And comes down in a hollow.")
    }

    func testLeaningKeepsTheHeading() {
        let slope = SIMD3<Double>(0, 1, 1).normalized()!
        assertClose(Solver.lean(to: slope).rotate([0, 1, 0]), slope)
        assertClose(Solver.lean(to: -slope).rotate([0, 1, 0]), slope, "The other side of the same surface.")
        assertClose(Solver.lean(to: slope).rotate([1, 0, 0]), [1, 0, 0])
        assertClose(Solver.lean(to: [1, 0, 0]).rotate([0, 1, 0]), [1, 0, 0], "A wall.")
    }

    func testSizeStaysWithinLimits() {
        assertClose(Solver.limit([0.1, 5, -9], [1, 1, 1], [2, 2, 2]), [1, 2, -2])
        assertClose(Solver.limit([0.1, 5, -9], nil, [2, 2, 2]), [0.1, 2, -2])
        assertClose(Solver.limit([0.1, 5, -9], [1, 1, 1], nil), [1, 5, -9])
    }

    func testAMixCountsSharesInProportion() throws {
        let a = Transform(translation: .zero), b = Transform(translation: [4, 0, 0], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 90), scale: [3, 3, 3])
        let mixed = try XCTUnwrap(Solver.mix([(a, 1), (b, 1)]))
        assertClose(mixed.translation, [2, 0, 0])
        assertClose(mixed.scale, [2, 2, 2])
        assertClose(mixed.rotation.rotate([1, 0, 0]), Quatd(axis: [0, 1, 0], angleDegrees: 45).rotate([1, 0, 0]))
        assertClose(try XCTUnwrap(Solver.mix([(a, 30), (b, 10)])).translation, [1, 0, 0])
        assertClose(try XCTUnwrap(Solver.mix([(a, 0), (b, 0.2)])).translation, [4, 0, 0])
        XCTAssertNil(Solver.mix([(a, 0)]))
        // The same turn written with the other sign is still the same turn.
        let q = b.rotation, other = Transform(translation: [4, 0, 0], rotation: Quatd(x: -q.x, y: -q.y, z: -q.z, w: -q.w))
        assertClose(try XCTUnwrap(Solver.mix([(b, 1), (other, 1)])).rotation.rotate([1, 0, 0]), q.rotate([1, 0, 0]))
    }

    /// The lid turns 40 degrees, and the latch slides 3 cm.
    func testALidMovesItsLatch() {
        let rule = LinkedMovement(source: .init(.turn, .x, from: 0, to: 40), result: .init(.move, .z, from: 0.01, to: 0.04)), latch = Transform(translation: [1, 2, 0.01])
        for (degrees, z) in [(-20.0, 0.01), (0, 0.01), (20, 0.025), (40, 0.04), (90, 0.04)] {
            let lid = Transform(translation: [0, 5, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: degrees))
            assertClose(Solver.write(Solver.value(Solver.read(rule.source, of: lid), rule), rule.result, to: latch).translation, [1, 2, z], "\(degrees)°")
        }
        var free = rule
        free.goesOn = true
        XCTAssertEqual(Solver.value(80, free), 0.07, accuracy: 1e-12)
        XCTAssertFalse(rule.passesFullCircle)
        free.source.end = 360
        XCTAssertTrue(free.passesFullCircle)
    }

    func testTurnsAreReadAndWrittenAroundOneAxis() {
        func turned(_ degrees: Double) -> Transform { Transform(translation: .zero, rotation: Quatd(axis: [0, 0, 1], angleDegrees: degrees)) }
        let channel = LinkedMovement.Channel(.turn, .z, from: 0, to: 90)
        for degrees in [-170.0, -30, 0, 75, 179] {
            XCTAssertEqual(Solver.read(channel, of: Solver.write(degrees, channel, to: turned(30))), degrees, accuracy: 1e-9)
        }
        // From 90 to 270 degrees passes the place where the reading starts anew.
        let wide = LinkedMovement(source: .init(.turn, .z, from: 90, to: 270), result: .init(.move, .x, from: 0, to: 1))
        for degrees in [90.0, 135, 180, 225, 270] {
            XCTAssertEqual(Solver.value(Solver.read(wide.source, of: turned(degrees)), wide), (degrees - 90) / 180, accuracy: 1e-9, "\(degrees)°")
        }
    }
}
