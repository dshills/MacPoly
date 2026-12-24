import XCTest
import simd
@testable import PolyCore

final class CurveEditingTests: XCTestCase {
    /// Two hundred points with uneven handles, thickness and tilt.
    static func wavy(_ count: Int = 200, cyclic: Bool = false) -> CurveSource {
        CurveSource(points: (0..<count).map { i in
            let t = Double(i), p = cyclic ? SIMD3(cos(2 * .pi * t / Double(count)) * 10, sin(t) * 0.2, sin(2 * .pi * t / Double(count)) * 10)
                : SIMD3(t * 0.5, sin(t * 0.7), cos(t * 0.4))
            return CurvePoint(p, incoming: p - SIMD3(0.12, 0.05, 0), outgoing: p + SIMD3(0.14, 0.03, 0.02),
                              radius: 1 + 0.2 * sin(t), tilt: 0.1 * cos(t))
        }, basis: .bezier, cyclic: cyclic)
    }

    private func move(_ delta: SIMD3<Double>, soft: Double? = nil, individual: Bool = false) -> CurveEdit {
        .transform(MeshEditTransform(.move(delta), pivot: .zero, individualOrigins: individual, proportionalRadius: soft, falloff: .linear),
                   world: matrix_identity_double4x4)
    }

    func testInsertKeepsPathThicknessAndTrim() throws {
        for basis in [CurveSource.Basis.poly, .bezier] {
            for cyclic in [false, true] {
                var curve = Self.wavy(9, cyclic: cyclic)
                curve.basis = basis
                if !cyclic { curve.taperStart = 0.5; curve.taperEnd = 2; curve.trimStart = 0.21; curve.trimEnd = 0.83 }
                let segments = curve.segmentCount
                for segment in 0..<segments {
                    let f = 0.37
                    let (made, chosen) = try curve.applying(.insert(segment: segment, at: f), to: .init())
                    XCTAssertEqual(made.points.count, 10)
                    XCTAssertEqual(chosen.points, [segment + 1])
                    var worst = 0.0
                    for s in 0..<segments {
                        for k in 0...16 {
                            let u = Double(k) / 16
                            let there = s < segment ? Double(s) + u : s > segment ? Double(s + 1) + u
                                : u <= f ? Double(s) + u / f : Double(s + 1) + (u - f) / (1 - f)
                            worst = max(worst, simd_distance(curve.location(at: (Double(s) + u) / Double(segments)), made.location(at: there / Double(segments + 1))))
                        }
                    }
                    XCTAssertLessThan(worst, 1e-9, "\(basis) \(cyclic) \(segment)")
                    let a = try curve.frames(), b = try made.frames()
                    XCTAssertEqual(simd_distance(a.first!.position, b.first!.position), 0, accuracy: 1e-9)
                    XCTAssertEqual(simd_distance(a.last!.position, b.last!.position), 0, accuracy: 1e-9)
                    if !cyclic { XCTAssertEqual(made.points[0].radius * made.taperStart, curve.points[0].radius * curve.taperStart, accuracy: 1e-12) }
                }
            }
        }
        XCTAssertThrowsError(try Self.wavy(4).applying(.insert(segment: 3, at: 0.5), to: .init()))
        XCTAssertThrowsError(try Self.wavy(4).applying(.insert(segment: 1, at: 1), to: .init()))
        XCTAssertThrowsError(try Self.wavy(4).applying(.insert(segment: 1, at: .nan), to: .init()))
    }

    func testInsertBesideAutomaticHandlesKeepsThePath() throws {
        let start = try Self.wavy(7).applying(.handles(.smooth), to: .all(of: Self.wavy(7))).0
        let made = try start.applying(.insert(segment: 2, at: 0.6), to: .init()).0
        XCTAssertEqual(made.points[2].outgoingKind, .aligned)
        XCTAssertEqual(made.points[5].outgoingKind, .smooth)
        for k in 0...20 {
            let u = Double(k) / 20
            XCTAssertLessThan(simd_distance(start.location(at: (1 + u) / 6), made.location(at: (1 + u) / 7)), 1e-9)
            XCTAssertLessThan(simd_distance(start.location(at: (3 + u) / 6), made.location(at: (4 + u) / 7)), 1e-9)
            XCTAssertLessThan(simd_distance(start.location(at: (2 + 0.6 * u) / 6), made.location(at: (2 + u) / 7)), 1e-9)
        }
        // A later edit elsewhere must not bend the inserted part.
        let later = try made.applying(move([0, 1, 0]), to: .init(points: [7])).0
        XCTAssertEqual(Array(later.points[..<6]), Array(made.points[..<6]))
    }

    func testMovingPointsCarriesHandlesAndLeavesOthersExact() throws {
        let curve = Self.wavy(12)
        let made = try curve.applying(move([1, 2, 3]), to: .init(points: [4])).0
        XCTAssertEqual(made.points[4].position, curve.points[4].position + [1, 2, 3])
        XCTAssertEqual(simd_distance(made.points[4].outgoing! - made.points[4].position, curve.points[4].outgoing! - curve.points[4].position), 0, accuracy: 1e-12)
        for i in 0..<12 where i != 4 { XCTAssertEqual(made.points[i], curve.points[i]) }
        let handle = try curve.applying(move([0, 0, 1]), to: .init(items: [.init(4, .incoming)])).0
        XCTAssertEqual(handle.points[4].position, curve.points[4].position)
        XCTAssertEqual(handle.points[4].outgoing, curve.points[4].outgoing)
        XCTAssertNotEqual(handle.points[4].incoming, curve.points[4].incoming)
    }

    func testTransformUsesWorldPivotSoftSelectAndOwnOrigins() throws {
        let line = CurveSource(points: (0..<5).map { CurvePoint([Double($0), 0, 0]) })
        let world = Transform(translation: [10, 0, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: 90), scale: [2, 2, 2]).matrix
        let soft = MeshEditTransform(.move([0, 0, 4]), pivot: .zero, proportionalRadius: 4, falloff: .linear)
        let made = try line.applying(.transform(soft, world: world), to: .init(points: [2])).0
        // Neighbours are two meters away in the world: half of the reach.
        XCTAssertEqual(made.points.map { $0.position.z }, [0, 1, 2, 1, 0])
        let turn = MeshEditTransform(.rotate(degrees: 90, axis: [0, 0, 1]), pivot: [10, 0, 0])
        let turned = try line.applying(.transform(turn, world: world), to: .all(of: line)).0
        XCTAssertEqual(simd_distance(turned.points[3].position, [0, 3, 0]), 0, accuracy: 1e-12)
        var bezier = line
        bezier.basis = .bezier
        bezier.points[2].outgoing = [2.5, 0, 0]
        let own = MeshEditTransform(.scale([2, 2, 2]), pivot: [50, 50, 50], individualOrigins: true)
        let scaled = try bezier.applying(.transform(own, world: world), to: .init(points: [1, 2])).0
        XCTAssertEqual(simd_distance(scaled.points[2].position, [2, 0, 0]), 0, accuracy: 1e-12)
        XCTAssertEqual(simd_distance(scaled.points[2].outgoing!, [3, 0, 0]), 0, accuracy: 1e-12)
        XCTAssertThrowsError(try line.applying(.transform(own, world: simd_double4x4(diagonal: [1, 0, 1, 1])), to: .init(points: [1])))
        XCTAssertThrowsError(try line.applying(move([1, 0, 0]), to: .init()))
        XCTAssertThrowsError(try line.applying(move([1, 0, 0]), to: .init(points: [9])))
        XCTAssertThrowsError(try line.applying(move([1, 0, 0]), to: .init(items: [.init(1, .incoming)])))
    }

    func testSmoothAndStraightHandlesFollowNeighbours() throws {
        var curve = CurveSource(points: [[0, 0, 0], [3, 0, 0], [6, 0, 0], [9, 0, 0]].map { CurvePoint($0) }, basis: .bezier)
        curve = try curve.applying(.handles(.smooth), to: .init(points: [1])).0
        curve = try curve.applying(.handles(.straight), to: .init(points: [2])).0
        let moved = try curve.applying(move([0, 3, 0]), to: .init(points: [0, 3])).0
        let p = moved.points[1]
        XCTAssertLessThan(p.outgoing!.y, 0)
        XCTAssertGreaterThan(p.incoming!.y, 0)
        XCTAssertEqual(simd_length(simd_cross(p.incoming! - p.position, p.outgoing! - p.position)), 0, accuracy: 1e-12)
        XCTAssertEqual(simd_distance(moved.points[2].outgoing!, [7, 1, 0]), 0, accuracy: 1e-12)
        XCTAssertEqual(moved.points[1].position, curve.points[1].position)
        // Pulling an automatic handle takes it over, and the other side stays in line.
        let pulled = try curve.applying(move([0, 1, 0]), to: .init(items: [.init(1, .outgoing)])).0
        XCTAssertEqual(pulled.points[1].outgoingKind, .aligned)
        XCTAssertEqual(pulled.points[1].incomingKind, .aligned)
        XCTAssertEqual(simd_distance(simd_normalize(pulled.points[1].incoming! - [3, 0, 0]), -simd_normalize([1, 1, 0])), 0, accuracy: 1e-12)
        XCTAssertEqual(simd_distance(pulled.points[1].incoming!, [3, 0, 0]), 1, accuracy: 1e-12)
        let free = try curve.applying(move([0, 1, 0]), to: .init(items: [.init(2, .outgoing)])).0
        XCTAssertEqual(free.points[2].outgoingKind, .free)
        XCTAssertEqual(free.points[2].incomingKind, .straight)
    }

    func testHandleTypesKeepUntypedShapesAndNeedBezier() throws {
        let curve = Self.wavy(6)
        let free = try curve.applying(.handles(.free), to: .all(of: curve)).0
        for k in 0...60 { XCTAssertEqual(free.location(at: Double(k) / 60), curve.location(at: Double(k) / 60)) }
        var poly = curve
        poly.basis = .poly
        XCTAssertThrowsError(try poly.applying(.handles(.free), to: .all(of: poly)))
        XCTAssertThrowsError(try curve.applying(.handles(.free), to: .init()))
    }

    func testExtrudeEndsOnly() throws {
        let curve = Self.wavy(5)
        let (made, chosen) = try curve.applying(.extrude([1, 0, 0]), to: .init(points: [4]))
        XCTAssertEqual(made.points.count, 6)
        XCTAssertEqual(chosen.points, [5])
        XCTAssertEqual(made.points[5].position, curve.points[4].position + [1, 0, 0])
        for k in 0...12 { XCTAssertLessThan(simd_distance(made.location(at: Double(k) / 15), curve.location(at: Double(k) / 12)), 1e-9) }
        let both = try curve.applying(.extrude([0, 1, 0]), to: .init(points: [0, 4], active: 0))
        XCTAssertEqual(both.0.points.count, 7)
        XCTAssertEqual(both.1.points, [0, 6])
        XCTAssertEqual(both.0.points[0].position, curve.points[0].position + [0, 1, 0])
        XCTAssertThrowsError(try curve.applying(.extrude([1, 0, 0]), to: .init(points: [2])))
        XCTAssertThrowsError(try curve.applying(.extrude(.zero), to: .init(points: [4])))
        XCTAssertThrowsError(try Self.wavy(5, cyclic: true).applying(.extrude([1, 0, 0]), to: .init(points: [4])))
    }

    func testDeleteRefusesTooFewPoints() throws {
        let curve = Self.wavy(5)
        XCTAssertEqual(try curve.applying(.delete, to: .init(points: [1, 3])).0.points, [curve.points[0], curve.points[2], curve.points[4]])
        XCTAssertThrowsError(try curve.applying(.delete, to: .init(points: 0..<4)))
        XCTAssertThrowsError(try curve.applying(.delete, to: .init(items: [.init(1, .incoming)])))
        XCTAssertThrowsError(try Self.wavy(4, cyclic: true).applying(.delete, to: .init(points: [0, 1])))
    }

    func testSplitAndJoinGiveTheSameTubeBack() throws {
        var curve = Self.wavy(9)
        curve.taperStart = 0.5
        curve.taperEnd = 1.5
        let split = try curve.split(at: 4)
        let first = split.0, second = try XCTUnwrap(split.1)
        XCTAssertEqual(first.points.count + second.points.count, 10)
        let whole = try curve.frames(), a = try first.frames(), b = try second.frames()
        XCTAssertEqual(a.last!.radius, whole[48].radius, accuracy: 1e-12)
        XCTAssertEqual(b.first!.radius, whole[48].radius, accuracy: 1e-12)
        for (x, y) in zip(a + b.dropFirst(), whole) { XCTAssertLessThan(simd_distance(x.position, y.position), 1e-9) }
        let joined = try first.joined(end: true, to: second, otherEnd: false)
        XCTAssertEqual(joined.points.count, 9)
        for k in 0...80 { XCTAssertLessThan(simd_distance(joined.location(at: Double(k) / 80), curve.location(at: Double(k) / 80)), 1e-9) }
        let thick = try joined.frames()
        for i in stride(from: 0, to: 97, by: 12) { XCTAssertEqual(thick[i].radius, whole[i].radius, accuracy: 1e-9) }
        // The other way round gives the same path, in the direction of the kept curve.
        let back = try second.joined(end: false, to: first, otherEnd: true)
        XCTAssertLessThan(simd_distance(back.points[0].position, curve.points[0].position), 1e-9)
        XCTAssertThrowsError(try curve.split(at: 0))
        XCTAssertThrowsError(try curve.split(at: 99))
        XCTAssertThrowsError(try curve.joined(end: true, to: Self.wavy(5, cyclic: true), otherEnd: false))
        var trimmed = curve
        trimmed.trimEnd = 0.5
        XCTAssertThrowsError(try trimmed.split(at: 4))
        XCTAssertThrowsError(try trimmed.joined(end: true, to: curve, otherEnd: false))
    }

    func testJoinAcrossAGapKeepsBothPathsAndThickness() throws {
        var left = Self.wavy(4), right = CurveSource(points: [CurvePoint([9, 0, 0]), CurvePoint([9, 5, 0])], bevelRadius: 0.16)
        left = try left.applying(.handles(.aligned), to: .all(of: left)).0
        right.points[1].incoming = [40, 40, 40] // Left over from an earlier curve type.
        let joined = try left.joined(end: true, to: right, otherEnd: true)
        XCTAssertEqual(joined.points.count, 6)
        XCTAssertEqual(joined.basis, .bezier)
        XCTAssertEqual(joined.points[4].position, [9, 5, 0])
        XCTAssertEqual(joined.points[4].radius, 2, accuracy: 1e-12)
        for k in 0...30 { XCTAssertLessThan(simd_distance(joined.location(at: Double(k) / 50), left.location(at: Double(k) / 30)), 1e-9) }
        XCTAssertLessThan(simd_distance(joined.location(at: 0.9), [9, 2.5, 0]), 1e-9)
    }

    func testCloseOpenAndReverse() throws {
        let curve = Self.wavy(6)
        let closed = try curve.applying(.close(true), to: .init()).0
        XCTAssertTrue(closed.closed)
        for k in 0...25 { XCTAssertLessThan(simd_distance(closed.location(at: Double(k) / 30), curve.location(at: Double(k) / 25)), 1e-9) }
        let open = try closed.applying(.close(false), to: .init()).0
        for k in 0...25 { XCTAssertLessThan(simd_distance(open.location(at: Double(k) / 25), curve.location(at: Double(k) / 25)), 1e-9) }
        XCTAssertThrowsError(try curve.applying(.close(false), to: .init()))
        XCTAssertThrowsError(try closed.applying(.close(true), to: .init()))
        var tapered = curve
        tapered.taperEnd = 0.2
        XCTAssertThrowsError(try tapered.applying(.close(true), to: .init()))
        var filled = CurveSource.circle()
        filled.fill = true
        XCTAssertThrowsError(try filled.applying(.close(false), to: .init()))
        XCTAssertThrowsError(try filled.split(at: 1))
        // Ends that already meet become one point.
        var loop = curve
        loop.points.append(CurvePoint(curve.points[0].position))
        let (met, kept) = try loop.applying(.close(true), to: .init(points: [6], active: 6))
        XCTAssertEqual(met.points.count, 6)
        XCTAssertEqual(kept, CurveSelection(points: [0], active: 0))

        tapered.trimStart = 0.1
        for source in [tapered, closed, Self.wavy(7, cyclic: true)] {
            let (back, chosen) = try source.applying(.reverse, to: .init(items: [.init(1, .incoming)], active: 1))
            let a = try source.frames(), b = try back.frames()
            XCTAssertEqual(a.count, b.count)
            for (x, y) in zip(a, b.reversed()) {
                XCTAssertLessThan(simd_distance(x.position, y.position), 1e-9)
                XCTAssertEqual(x.radius, y.radius, accuracy: 1e-12)
                XCTAssertLessThan(simd_distance(x.normal, y.normal), 1e-5)
            }
            let item = try XCTUnwrap(chosen.items.first)
            XCTAssertEqual(back.position(of: item), source.position(of: .init(1, .incoming)))
        }
        let opened = try Self.wavy(7, cyclic: true).split(at: 3)
        XCTAssertNil(opened.1)
        XCTAssertEqual(opened.0.points.count, 8)
        XCTAssertEqual(opened.0.points.first?.position, opened.0.points.last?.position)
    }

    func testRadiusAndTilt() throws {
        let curve = Self.wavy(5)
        let made = try curve.applying(.radius(factor: 2), to: .init(points: [1, 2])).0
        XCTAssertEqual(made.points[1].radius, curve.points[1].radius * 2)
        XCTAssertEqual(made.points[3], curve.points[3])
        XCTAssertEqual(try curve.applying(.tilt(radians: 0.5), to: .init(points: [2])).0.points[2].tilt, curve.points[2].tilt + 0.5)
        for bad in [0, -1, Double.nan, .infinity] { XCTAssertThrowsError(try curve.applying(.radius(factor: bad), to: .init(points: [1]))) }
        XCTAssertThrowsError(try curve.applying(.radius(factor: 1e300), to: .init(points: [1])).0.applying(.radius(factor: 1e300), to: .init(points: [1])))
        XCTAssertThrowsError(try curve.applying(.tilt(radians: .nan), to: .init(points: [1])))
    }

    func testFitKeepsToleranceCornersAndPressure() throws {
        // A quarter arc, a sharp corner and a straight side, with the shake of a hand.
        var samples: [CurvePoint] = []
        for i in 0...120 {
            let angle = Double(i) / 120 * .pi / 2, shake = 0.002 * sin(Double(i) * 1.7)
            samples.append(CurvePoint(SIMD3(sin(angle), 1 - cos(angle), 0) * (1 + shake), radius: 1))
        }
        for i in 1...120 { samples.append(CurvePoint([1 + Double(i) / 60, 1, 0.002 * sin(Double(i))], radius: 1 + Double(i) / 120)) }
        let fit = try CurveFit.bezier(samples, tolerance: 0.01, cornerDegrees: 45)
        XCTAssertLessThan(fit.count, 12)
        XCTAssertEqual(fit.first?.position, samples.first?.position)
        XCTAssertEqual(fit.last?.position, samples.last?.position)
        let corner = try XCTUnwrap(fit.dropFirst().dropLast().first { $0.incomingKind == .free })
        XCTAssertLessThan(simd_distance(corner.position, [1, 1, 0]), 0.03)
        let curve = CurveSource(points: fit, basis: .bezier)
        try curve.validate()
        let path = (0...4000).map { curve.location(at: Double($0) / 4000) }
        for sample in samples { XCTAssertLessThanOrEqual(path.map { simd_distance($0, sample.position) }.min()!, 0.0101) }
        XCTAssertEqual(fit.last!.radius, 2)
        for point in fit where point.incomingKind == .aligned {
            if let a = point.incoming, let b = point.outgoing {
                XCTAssertEqual(simd_dot(simd_normalize(a - point.position), simd_normalize(b - point.position)), -1, accuracy: 1e-9)
            }
        }
        XCTAssertNoThrow(try curve.frames())
        XCTAssertThrowsError(try CurveFit.bezier([CurvePoint(.zero)], tolerance: 0.1, cornerDegrees: 45))
        XCTAssertThrowsError(try CurveFit.bezier([CurvePoint(.zero), CurvePoint(.zero)], tolerance: 0.1, cornerDegrees: 45))
        XCTAssertThrowsError(try CurveFit.bezier(samples, tolerance: 0, cornerDegrees: 45))
        XCTAssertThrowsError(try CurveFit.bezier([CurvePoint(.zero), CurvePoint([.nan, 0, 0])], tolerance: 0.1, cornerDegrees: 45))
        XCTAssertEqual(try CurveFit.bezier([CurvePoint(.zero), CurvePoint([1, 0, 0])], tolerance: 0.1, cornerDegrees: 45).count, 2)
    }

    func testPickerFindsPointsHandlesAndSegments() throws {
        // Clip space is the picture itself: one unit is 100 points, y up.
        let size = SIMD2<Double>(200, 200), view = matrix_identity_double4x4
        let curve = CurveSource(points: [CurvePoint([-0.5, 0, 0], outgoing: [-0.5, 0.5, 0]), CurvePoint([0.5, 0, 0], incoming: [0.5, 0.5, 0])], basis: .bezier)
        let picker = CurvePicker(source: curve, world: matrix_identity_double4x4, viewProjection: view, viewport: size)
        XCTAssertEqual(picker.item(at: [51, 99]), .init(0))
        XCTAssertEqual(picker.item(at: [150, 52]), .init(1, .incoming))
        XCTAssertNil(picker.item(at: [100, 150]))
        XCTAssertEqual(picker.items(in: CGRect(x: 0, y: 90, width: 200, height: 20)).items, [.init(0), .init(1)])
        let lasso = ScreenRegion(outline: [[30, 20], [70, 20], [70, 120], [30, 120]])
        XCTAssertEqual(picker.items(where: lasso.contains).items, [.init(0), .init(0, .outgoing)])
        let hit = try XCTUnwrap(picker.segment(at: [100, 62.5]))
        XCTAssertEqual(hit.0, 0)
        XCTAssertEqual(hit.1, 0.5, accuracy: 0.02)
        XCTAssertNil(picker.segment(at: [100, 120]))
        let quiet = CurvePicker(source: curve, world: matrix_identity_double4x4, viewProjection: view, viewport: size, handles: [])
        XCTAssertNil(quiet.item(at: [150, 52]))
    }
}
