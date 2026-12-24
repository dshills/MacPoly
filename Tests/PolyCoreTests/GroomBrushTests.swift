import XCTest
import simd
@testable import PolyCore

final class GroomBrushTests: XCTestCase {
    private let ball = MeshHandle.uvSphere(radius: 1, segments: 32, rings: 16)
    private func fur() throws -> GroomResource { try .bind(to: ball, count: 600, length: 0.5, radius: 0.002, segments: 6, seed: 2) }
    private func lines(_ groom: GroomResource) throws -> [[SIMD3<Double>]] { try groom.deformed(on: ball, includeChildren: false).map(\.points) }
    private func long(_ points: [SIMD3<Double>]) -> Double { zip(points, points.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } }

    /// Over the top of the ball toward +X.
    private var stroke: [SculptSample] {
        (0..<12).map { i in
            let a = Double(i) * 0.08, b = Double(max(i - 1, 0)) * 0.08, here = SIMD3(sin(a), cos(a), 0)
            return SculptSample(position: here, normal: here, pressure: 1, delta: here - SIMD3(sin(b), cos(b), 0))
        }
    }

    func testHairKeepsItsLengthUnderEveryStylingBrush() throws {
        let groom = try fur(), before = try lines(groom)
        for kind in [GroomBrushKind.comb, .grab, .pinch, .puff, .slide] {
            for invert in [false, true] {
                let after = try lines(groom.applying(GroomBrush(kind: kind, radius: 0.5, strength: 1, invert: invert), samples: stroke, on: ball))
                XCTAssertNotEqual(after, before, "\(kind)")
                for (a, b) in zip(after, before) { XCTAssertEqual(long(a), long(b), accuracy: 1e-4, "\(kind)") }
            }
        }
    }

    func testCombLaysHairAlongTheStrokeAndOutsideTheBody() throws {
        let groom = try fur()
        var combed = groom
        for _ in 0..<6 { combed = try combed.applying(GroomBrush(kind: .comb, radius: 0.6, strength: 1), samples: stroke, on: ball) }
        var leaning = 0
        for line in try lines(combed) {
            for point in line.dropFirst() { XCTAssertGreaterThan(simd_length(point), 0.9) }
            if simd_distance(line[0], [0.4, 0.92, 0]) < 0.3 {
                leaning += 1
                XCTAssertGreaterThan(line.last!.x - line[0].x, 0.2)
            }
        }
        XCTAssertGreaterThan(leaning, 5)
        XCTAssertEqual(combed.guides.map(\.root), groom.guides.map(\.root))
    }

    func testPinchGathersAndPuffRaises() throws {
        let groom = try fur().applying(GroomBrush(kind: .comb, radius: 0.6, strength: 1), samples: stroke, on: ball)
        let dab = SculptSample(position: [0.4, 0.9165, 0], normal: [0.4, 0.9165, 0], pressure: 1)
        func measure(_ kind: GroomBrushKind, _ invert: Bool) throws -> (spread: Double, rise: Double) {
            let near = try lines(groom.applying(GroomBrush(kind: kind, radius: 0.5, strength: 0.8, invert: invert), samples: [dab, dab, dab], on: ball)).filter { simd_distance($0[0], dab.position) < 0.3 }
            let spread = near.map { line in let away = line.last! - dab.position; return simd_length(away - dab.normal * simd_dot(away, dab.normal)) }
            return (spread.reduce(0, +) / Double(near.count), near.map { simd_length($0.last!) }.reduce(0, +) / Double(near.count))
        }
        XCTAssertLessThan(try measure(.pinch, false).spread, try measure(.pinch, true).spread * 0.8)
        XCTAssertGreaterThan(try measure(.puff, false).rise, try measure(.puff, true).rise + 0.1)
    }

    func testSlideKeepsRootsOnTheSurface() throws {
        let groom = try fur(), moved = try groom.applying(GroomBrush(kind: .slide, radius: 0.6, strength: 1), samples: stroke, on: ball), index = try ball.makeSurfaceIndex().get()
        XCTAssertNotEqual(moved.guides.map(\.root), groom.guides.map(\.root))
        XCTAssertEqual(moved.guides.map(\.id), groom.guides.map(\.id))
        for line in try lines(moved) {
            XCTAssertLessThan(try XCTUnwrap(index.nearest(to: line[0])).distance, 1e-6)
            // Hair that stood up still does.
            XCTAssertGreaterThan(simd_dot(simd_normalize(line[1] - line[0]), simd_normalize(line[0])), 0.8)
        }
    }

    func testGrabHoldsTheTipsAndMirrors() throws {
        let groom = try fur(), dabs = (0..<4).map { SculptSample(position: [0.5, 0.866, 0], normal: [0.5, 0.866, 0], pressure: 1, delta: [0, 0, $0 == 0 ? 0 : 0.05]) }
        let after = try lines(groom.applying(GroomBrush(kind: .grab, radius: 0.3, strength: 1, symmetryX: true), samples: dabs, on: ball)), before = try lines(groom)
        func pulled(_ side: Double) -> Double { zip(after, before).filter { $0.1[0].x * side > 0.3 }.map { $0.0.last!.z - $0.1.last!.z }.max() ?? 0 }
        XCTAssertGreaterThan(pulled(1), 0.05)
        XCTAssertGreaterThan(pulled(-1), 0.05)
    }

    func testAStrokeInPiecesIsTheSameAsAllAtOnce() throws {
        let groom = try fur(), brush = GroomBrush(kind: .comb, radius: 0.5, strength: 0.7)
        var live = try GroomStroke(groom, brush: brush, on: ball)
        XCTAssertEqual(try live.result(), groom)
        for sample in stroke { try live.add(sample); _ = try live.result() }
        XCTAssertEqual(try live.result(), try groom.applying(brush, samples: stroke, on: ball))
    }
}
