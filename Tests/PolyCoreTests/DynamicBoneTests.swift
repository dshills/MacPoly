import Foundation
import PolyCore
import simd
import XCTest

final class DynamicBoneTests: XCTestCase {
    typealias A = DynamicBone.Anchor
    let identity = simd_quatd(real: 1, imag: SIMD3<Double>.zero)
    func testTenSecondsNeutralAndSettlingAfterImpulse() throws {
        let settings = DynamicBone()
        let anchors = (0...2400).map { i -> A in
            A([i <= 240 ? 0 : min(0.3, Double(i - 240) / 800), 0, 0])
        }
        let solution = try settings.solve(anchors, neutral: identity)
        XCTAssertLessThan(solution.offsets.prefix(240).map { simd_length($0) }.max()!, 0.0001)
        let peak = solution.offsets[480...].map { simd_length($0) }.max()!
        XCTAssertGreaterThan(solution.offsets[485].x, 0)
        XCTAssertLessThan(solution.offsets[720...].map { simd_length($0) }.max()!, peak * 0.01)
        let idle = try settings.solve(Array(repeating: A(.zero), count: 2401), neutral: identity)
        XCTAssertTrue(idle.offsets.allSatisfy { $0 == .zero })
    }

    func testSteadyTravelStopAndRest() throws {
        let steady = (0...2400).map { A([Double($0) / 480, 0, 0]) }
        var spring = DynamicBone()
        let travel = try spring.solve(steady, neutral: identity)
        XCTAssertLessThan(travel.offsets.map(simd_length).max()!, 1e-8)
        let stopped = Array(steady.prefix(241)) + Array(repeating: steady[240], count: 240)
        let path = try spring.solve(stopped, neutral: identity)
        XCTAssertGreaterThan(path.offset(at: 1.05).x, 0.005)
        XCTAssertLessThan(simd_length(path.offset(at: 2)), 0.0001)
        for i in (0...240).reversed() {
            XCTAssertLessThan(simd_distance(path.offset(at: Double(i) / 120), path.offsets[2 * i]), 1e-10)
        }
        spring.support = 1
        XCTAssertTrue(try spring.solve(stopped, neutral: identity).offsets.allSatisfy { $0 == .zero })
    }

    func testGravityAndReset() throws {
        let turn = simd_quatd(angle: .pi / 2, axis: [0, 0, 1])
        let rest = A(.zero, axes: turn)
        let spring = DynamicBone()
        let path = try spring.solve([rest, rest, A([100, 0, 0], cut: true)], neutral: identity)
        let expected = 9.81 * spring.gravityResponse / pow(2 * .pi * spring.frequency, 2)
        XCTAssertEqual(path.offsets[0].x, -expected, accuracy: 1e-8)
        XCTAssertEqual(path.offsets[1].y, expected, accuracy: 1e-8)
        XCTAssertEqual(path.offsets[2], .zero)
    }

    func testLowDampingUnderSustainedCompressionSettles() throws {
        let leaning = A(.zero, axes: simd_quatd(angle: .pi / 2, axis: [1, 0, 0]))
        let sequence = [A(.zero)] + Array(repeating: leaning, count: 2400)
        for hz in [3.0, 6, 12, 16] {
            var spring = DynamicBone()
            spring.frequency = hz
            spring.damping = 0.1
            spring.travel.z = spring.gravityResponse * 9.81 / (2 * pow(2 * .pi * hz, 2))
            let rest = try spring.solve([leaning], neutral: identity).offsets[0]
            let response = try spring.solve(sequence, neutral: identity)
            let error = response.offsets.suffix(240).map { abs($0.z - rest.z) }.max()!
            XCTAssertLessThan(error, 1e-7)
        }
    }

    func testCompressedRestAndReleaseUseTheSameEquilibrium() throws {
        var spring = DynamicBone()
        spring.travel.z = 0.004
        let angle = simd_quatd(angle: -Double.pi / 3, axis: [1, 0, 0])
        let lean = A(.zero, axes: angle)
        var sequence = Array(repeating: lean, count: 241)
        sequence += (1...120).map { i in A(.zero, axes: simd_slerp(angle, identity, Double(i)/120)) }
        sequence += Array(repeating: A(.zero), count: 240)
        let response = try spring.solve(sequence, neutral: identity)
        let settled = response.offsets[0]
        XCTAssertGreaterThan(abs(settled.z), 0.0028)
        XCTAssertLessThan(abs(settled.z), spring.travel.z)
        XCTAssertLessThan(response.offsets.prefix(241).map { simd_distance($0, settled) }.max()!, 1e-8)
        XCTAssertTrue(response.offsets.allSatisfy { abs($0.z) <= spring.travel.z + 1e-10 })
        XCTAssertLessThan(simd_length(try XCTUnwrap(response.offsets.last)), 0.00001)
        let contact = DynamicBone.Capsule([-0.043, -1, 0], [-0.043, 1, 0], radius: 0.04)
        let left = try spring.solve([A(.zero, axes: angle, contacts: [contact])], neutral: identity)
        XCTAssertEqual(simd_length(left.offsets[0]), 0, accuracy: 1e-9)
        XCTAssertEqual(try spring.solve([lean], neutral: identity).offsets[0], settled)
    }

    func testCloseArmSupportsMotionWithoutOverridingHardContact() throws {
        let leaning = simd_quatd(angle: 0.5, axis: SIMD3<Double>(1, 0, 0))
        func settled(_ gap: Double) throws -> SIMD3<Double> {
            let wall = DynamicBone.Capsule([gap + 0.04, -1, 0], [gap + 0.04, 1, 0], radius: 0.04)
            let rest = A(.zero, axes: leaning, contacts: [wall])
            return try DynamicBone().solve([rest], neutral: identity).offsets[0]
        }
        XCTAssertEqual(try settled(0.01), .zero)
        XCTAssertGreaterThan(try simd_length(settled(0.1)), 0.001)
        XCTAssertEqual(try settled(-0.003).x, -0.003, accuracy: 1e-7)
    }

    func testContactAndDiagnostics() throws {
        var anchor = A(.zero, contacts: [.init([-0.02, -1, 0], [-0.02, 1, 0], radius: 0.025)])
        var spring = DynamicBone()
        XCTAssertEqual(try spring.solve([anchor], neutral: identity).offsets[0].x, 0.005, accuracy: 1e-8)
        anchor.contacts[0].radius = 1
        XCTAssertThrowsError(try spring.solve([anchor], neutral: identity)) { error in
            XCTAssertEqual(error as? DynamicBone.Failure, .impossibleContact(sample: 0, collider: 0))
        }
        XCTAssertThrowsError(try spring.solve([A(.zero)], neutral: identity, cancelled: { true }))
        spring.damping = .nan
        XCTAssertThrowsError(try spring.solve([A(.zero)], neutral: identity))
    }

    func testTravelingCycleAndHalfFrames() throws {
        let anchors = (0...240).map { i -> A in
            let t = Double(i) / 240
            return A([t, 0.04 * cos(t * .pi * 4), 0])
        }
        let cycle = try DynamicBone().solve(anchors, neutral: identity, looping: true)
        XCTAssertEqual(cycle.offsets.first, cycle.offsets.last)
        XCTAssertGreaterThan(simd_length(cycle.offsets[0]), 0.001)
        for fps in [24, 30, 60] {
            for i in 0...(2 * fps) {
                XCTAssertEqual(cycle.offset(at: Double(i) / Double(2 * fps)).y,
                               cycle.offsets[i * 120 / fps].y, accuracy: 1e-9)
            }
        }
    }
}
