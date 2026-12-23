import XCTest
import simd
@testable import PolyCore
import PolyGeometry

final class CurvePathTests: XCTestCase {
    private func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>, basis: CurveSource.Basis = .poly, tilt: Double = 0) -> CurveSource {
        CurveSource(points: [CurvePoint(a, outgoing: a + (b - a) / 3), CurvePoint(b, incoming: b - (b - a) / 3, tilt: tilt)], basis: basis)
    }

    private func helix(turns: Int = 3) -> CurveSource {
        let step = Double.pi / 4, handle = 4.0 / 3 * tan(step / 4), rise = 0.1
        return CurveSource(points: (0...turns * 8).map { i in
            let a = Double(i) * step, p = SIMD3(cos(a), Double(i) * rise, sin(a))
            let d = SIMD3(-sin(a) * handle, rise / 3, cos(a) * handle)
            return CurvePoint(p, incoming: p - d, outgoing: p + d)
        }, basis: .bezier)
    }

    private func close(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tolerance: Double, _ note: String = "", line: UInt = #line) {
        XCTAssertLessThan(simd_distance(a, b), tolerance, "\(a) is not \(b) \(note)", line: line)
    }

    func testStraightCurveLeavesAMeshAsItWasOnEveryAxis() throws {
        let mesh = try MeshHandle.uvSphere(radius: 0.7, segments: 12, rings: 8).commitTriangulate().get().mesh
        for axis in Axis3D.allCases {
            let start = simd_dot(mesh.bounds.min, axis.unitVector)
            for basis in [CurveSource.Basis.poly, .bezier] {
                let path = try CurvePath(line(axis.unitVector * start, axis.unitVector * 3, basis: basis))
                XCTAssertEqual(path.length, 3 - start, accuracy: 1e-12)
                let bent = try mesh.bending(along: path, settings: .init(target: nil, axis: axis))
                for (a, b) in zip(mesh.vertices, bent.vertices) {
                    close(SIMD3(a.position.x, a.position.y, a.position.z), SIMD3(b.position.x, b.position.y, b.position.z), 1e-9, "\(axis) \(basis)")
                }
            }
        }
    }

    func testCircleHasKnownPositionsAndDirections() throws {
        let path = try CurvePath(.circle(radius: 2))
        XCTAssertTrue(path.closed)
        XCTAssertEqual(path.length, 4 * .pi, accuracy: 2e-3)
        for (part, place, along) in [(0.0, SIMD3<Double>(2, 0, 0), SIMD3<Double>(0, -1, 0)), (0.25, [0, -2, 0], [-1, 0, 0]),
                                     (0.5, [-2, 0, 0], [0, 1, 0]), (0.75, [0, 2, 0], [1, 0, 0]), (1, [2, 0, 0], [0, -1, 0]),
                                     (1.25, [0, -2, 0], [-1, 0, 0]), (-0.25, [0, 2, 0], [1, 0, 0])] {
            let frame = path.frame(at: path.length * part)
            close(frame.position, place, 1e-6)
            close(frame.tangent, along, 1e-6)
            close(frame.normal, place / 2, 1e-6)
        }
        // The Bézier circle leaves a true one by at most 0.03 percent. Equal distances make equal angles.
        for i in 0..<100 {
            let p = path.frame(at: path.length * Double(i) / 100).position
            XCTAssertEqual(simd_length(p), 2, accuracy: 6e-4)
            XCTAssertEqual(remainder(atan2(p.y, p.x) + 2 * .pi * Double(i) / 100, 2 * .pi), 0, accuracy: 2e-3)
        }
    }

    func testHelixNeverRollsMoreThanItTurns() throws {
        let path = try CurvePath(helix())
        XCTAssertFalse(path.closed)
        XCTAssertEqual(path.length, 24 * hypot(.pi / 4, 0.1), accuracy: 0.01)
        let steps = 3000
        var prior = path.frame(at: 0)
        for i in 1...steps {
            let next = path.frame(at: path.length * Double(i) / Double(steps))
            XCTAssertEqual(simd_dot(next.tangent, next.normal), 0, accuracy: 1e-9)
            // Turning about the tangent would show as movement of the normal toward the binormal.
            XCTAssertLessThan(abs(simd_dot(next.normal - prior.normal, prior.binormal)), 1e-4)
            XCTAssertLessThan(simd_distance(next.normal, prior.normal), 0.01)
            prior = next
        }
    }

    func testClosedCurveInSpaceJoinsAndSpreadsItsTwist() throws {
        let points = (0..<8).map { i -> SIMD3<Double> in
            let a = Double(i) * .pi / 4
            return [2 * cos(a), sin(2 * a), 2 * sin(a) + 0.5 * cos(3 * a)]
        }
        let curve = CurveSource(points: points.map { CurvePoint($0) }, basis: .nurbs, cyclic: true, knots: .uniform)
        let path = try CurvePath(curve)
        let small = path.length * 1e-6
        let before = path.frame(at: path.length - small), after = path.frame(at: small)
        close(before.position, after.position, small * 3)
        close(before.tangent, after.tangent, 1e-4)
        close(before.normal, after.normal, 1e-4)
        let steps = 4000
        let rates = (0..<steps).map { i -> Double in
            let a = path.frame(at: path.length * Double(i) / Double(steps)), b = path.frame(at: path.length * Double(i + 1) / Double(steps))
            return simd_dot(b.normal - a.normal, a.binormal)
        }
        let mean = rates.reduce(0, +) / Double(steps)
        for rate in rates { XCTAssertEqual(rate, mean, accuracy: 2e-4, "The seam twist is not spread evenly") }
    }

    func testDistancesUseTheCurveAndNotItsDisplayResolution() throws {
        var curve = CurveSource.circle(radius: 1)
        let fine = try CurvePath(curve)
        curve.resolution = 1
        let coarse = try CurvePath(curve)
        XCTAssertEqual(coarse.length, fine.length)
        close(coarse.frame(at: 1).position, fine.frame(at: 1).position, 1e-12)
    }

    func testTransformIsMeasuredInTheChangedObjectAndNeverMirrors() throws {
        let curve = line(.zero, [1, 0, 0])
        let scaled = try CurvePath(curve, transform: Transform(translation: [0, 5, 0], scale: [3, 1, 1]).matrix)
        XCTAssertEqual(scaled.length, 3, accuracy: 1e-12)
        close(scaled.frame(at: 1.5).position, [1.5, 5, 0], 1e-9)
        let mirrored = try CurvePath(curve, transform: Transform(scale: [-1, 1, 1]).matrix).frame(at: 0.5)
        close(simd_cross(mirrored.tangent, mirrored.normal), mirrored.binormal, 1e-12)
        XCTAssertThrowsError(try CurvePath(curve, transform: Transform(scale: [0, 1, 1]).matrix))
        XCTAssertThrowsError(try CurvePath(line(.zero, .zero)))
        XCTAssertThrowsError(try CurvePath(line(.zero, [1e-8, 0, 0])))
    }

    func testPolylineCornersTurnWithoutLeavingTheLine() throws {
        let path = try CurvePath(CurveSource(points: [CurvePoint([0, 0, 0]), CurvePoint([2, 0, 0]), CurvePoint([2, 0, 2])]))
        XCTAssertEqual(path.length, 4, accuracy: 1e-12)
        close(path.frame(at: 1).position, [1, 0, 0], 1e-12)
        close(path.frame(at: 1).tangent, [1, 0, 0], 1e-9)
        close(path.frame(at: 2).position, [2, 0, 0], 1e-12)
        close(path.frame(at: 3).position, [2, 0, 1], 1e-12)
        close(path.frame(at: 3).tangent, [0, 0, 1], 1e-9)
        close(path.frame(at: 5).position, [2, 0, 3], 1e-9)
        close(path.frame(at: -1).position, [-1, 0, 0], 1e-9)
    }

    func testBendPlacesOffsetRollAndStretch() throws {
        let strip = try MeshHandle.plane(width: 1, depth: 0.2, segX: 32, segZ: 1).commitTriangulate().get().mesh
        let path = try CurvePath(.circle(radius: 2))
        let quarter = path.length / 4
        func points(_ settings: CurveDeformSettings) throws -> [SIMD3<Double>] {
            let bent = try strip.bending(along: path, settings: settings)
            return withExtendedLifetime(bent) { bent.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) } }
        }
        let whole = try points(.init(target: nil, stretch: true))
        for (source, bent) in zip(strip.vertices, whole) {
            let place = path.frame(at: (source.position.x + 0.5) * path.length)
            close(bent, place.position + place.binormal * source.position.z, 1e-9)
        }
        let first = try XCTUnwrap(strip.vertices.firstIndex { $0.position.x == -0.5 && $0.position.z < 0 })
        close(try points(.init(target: nil, offset: quarter))[first], path.frame(at: quarter).position + SIMD3(0, 0, -0.1) * path.frame(at: quarter).binormal.z, 1e-6)
        let rolled = try points(.init(target: nil, rollDegrees: 90))[first]
        close(rolled, [2.1, 0, 0], 1e-6)
        XCTAssertThrowsError(try strip.bending(along: path, settings: .init(target: nil, axis: .y, stretch: true))) {
            XCTAssertTrue($0.localizedDescription.contains("flat along Y"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try strip.bending(along: path, settings: .init(target: nil, offset: .nan)))
    }

    func testBendCarriesEveryAttribute() throws {
        let sharp = UInt32(PG_EDGE_SHARP.rawValue), seam = UInt32(PG_EDGE_SEAM.rawValue)
        var mesh = MeshHandle.plane(width: 4, depth: 1, segX: 40, segZ: 4)
        mesh = try mesh.setEdgeFlags(edgeIDs: [mesh.edges[3].id, mesh.edges[9].id], setFlags: seam).get().mesh
        mesh = try mesh.setEdgeFlags(edgeIDs: [mesh.edges[5].id], setFlags: sharp).get().mesh
        mesh = try mesh.settingCreases(edgeIDs: [mesh.edges[7].id], weights: [0.4])
        mesh = try mesh.addingUVLayer(name: "Decal", coordinates: XCTUnwrap(mesh.uvCoordinates()))
        mesh = try mesh.weightedNormals(.init()).get().mesh
        let path = try CurvePath(.circle(radius: 2))
        let bent = try mesh.bending(along: path, settings: .init(target: nil))
        XCTAssertTrue(bent.validate().isValid)
        XCTAssertEqual(bent.vertices.map(\.id), mesh.vertices.map(\.id))
        XCTAssertEqual(bent.faceCount, mesh.faceCount * 2)
        XCTAssertEqual(bent.uvLayers, mesh.uvLayers)
        let flags = Dictionary(uniqueKeysWithValues: bent.edges.map { ($0.id, $0.flags) })
        for edge in mesh.edges { XCTAssertEqual(flags[edge.id], edge.flags) }
        // The plane faces the curve's normal, which is outward on this circle.
        let authored = UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue)
        let positions = Dictionary(uniqueKeysWithValues: bent.vertices.map { ($0.id, $0.position) })
        defer { withExtendedLifetime(bent) {} }
        XCTAssertTrue(bent.corners.allSatisfy { $0.flags & authored != 0 })
        for corner in bent.corners {
            let p = try XCTUnwrap(positions[corner.vertexID])
            let out = simd_normalize(SIMD3(p.x, p.y, 0)), n = corner.splitNormal
            close(SIMD3(Double(n.x), Double(n.y), Double(n.z)), out, 2e-3)
        }
    }

    func testNormalsStaySquareToATwistedSurface() throws {
        let strip = try MeshHandle.plane(width: 2, depth: 2, segX: 80, segZ: 80).weightedNormals(.init()).get().mesh
        let path = try CurvePath(line([-1, 0, 0], [1, 0, 0], basis: .bezier, tilt: 1.2))
        let bent = try strip.bending(along: path, settings: .init(target: nil))
        let positions = Dictionary(uniqueKeysWithValues: bent.vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) })
        defer { withExtendedLifetime(bent) {} }
        let corners = bent.corners
        var worst = 1.0
        for i in stride(from: 0, to: corners.count, by: 3) {
            let p = (0..<3).map { positions[corners[i + $0].vertexID]! }
            let face = simd_normalize(simd_cross(p[1] - p[0], p[2] - p[0]))
            for k in 0..<3 {
                let n = corners[i + k].splitNormal
                worst = min(worst, simd_dot(face, SIMD3(Double(n.x), Double(n.y), Double(n.z))))
            }
        }
        XCTAssertGreaterThan(worst, 0.999)
    }

    // MARK: - Array

    private let unit = -0.5...0.5

    func testSpacingLeavesNoGapOrOverlapAtTheEnds() throws {
        func layout(_ spacing: CurveArraySettings.Spacing, count: Int = 5, distance: Double = 1, gap: Double = 0, offset: Double = 0,
                    length: Double = 10, closed: Bool = false) throws -> CurveArraySettings.Layout {
            try CurveArraySettings(target: nil, spacing: spacing, count: count, distance: distance, gap: gap, offset: offset)
                .layout(length: length, closed: closed, extent: unit)
        }
        XCTAssertEqual(try layout(.count), .init(count: 5, first: 0, pitch: 2.5, reference: 0))
        XCTAssertEqual(try layout(.count, offset: 2), .init(count: 5, first: 2, pitch: 2, reference: 0))
        XCTAssertEqual(try layout(.count, closed: true).pitch, 2, "A copy on the seam would be doubled")
        XCTAssertEqual(try layout(.count, count: 1).count, 1)
        XCTAssertEqual(try layout(.distance).count, 11)
        XCTAssertEqual(try layout(.distance, closed: true).count, 10)
        XCTAssertEqual(try layout(.distance, distance: 0.1).count, 101, "Rounding dropped the last copy")
        XCTAssertEqual(try layout(.distance, distance: 0.1, closed: true).count, 100)
        XCTAssertEqual(try layout(.distance, distance: 3).count, 4)
        for gap in [-0.35, 0, 0.3, 1.7, 40] {
            for (offset, closed) in [(0.0, false), (1.3, false), (0, true)] {
                let fit = try layout(.fit, gap: gap, offset: offset, closed: closed)
                XCTAssertEqual(fit.first - 0.5, offset, accuracy: 1e-12)
                let last = fit.first + fit.pitch * Double(fit.count - 1) + 0.5
                XCTAssertEqual(last, closed ? 10 + 1 - fit.pitch : 10, accuracy: 1e-9)
                if fit.count > 2 { XCTAssertEqual(fit.pitch, 1 + gap, accuracy: (1 + gap) / 2 + 1e-9) }
            }
        }
        XCTAssertEqual(try layout(.fit, length: 1), .init(count: 1, first: 0.5, pitch: 0, reference: 0))
        XCTAssertEqual(try layout(.fit, length: 1.5), .init(count: 1, first: 0.75, pitch: 0, reference: 0), "Two copies would overlap")
        for step in 20...200 {
            for closed in [false, true] {
                let fit = try layout(.fit, length: Double(step) / 10, closed: closed)
                XCTAssertGreaterThanOrEqual(fit.pitch, 1 - 1e-8, "Copies overlap on \(step)")
                XCTAssertLessThan(fit.pitch, 2, "A copy is missing on \(step)")
            }
        }
        let failures: [(() throws -> CurveArraySettings.Layout, String)] = [
            ({ try layout(.fit, length: 0.9) }, "One copy is 1 m long"), ({ try layout(.fit, gap: -1) }, "on top of each other"),
            ({ try layout(.count, offset: 10) }, "outside the curve"), ({ try layout(.count, offset: -1) }, "outside the curve"),
            ({ try layout(.distance, distance: 1e-6) }, "more than 100000 copies"), ({ try layout(.distance, distance: 0) }, "positive distance"),
            ({ try layout(.count, count: 0) }, "between 1 and"), ({ try layout(.count, count: 100_001) }, "between 1 and")]
        for (make, message) in failures {
            XCTAssertThrowsError(try make(), message) { XCTAssertTrue($0.localizedDescription.contains(message), $0.localizedDescription) }
        }
    }

    func testCopiesAreRigidOrientedAndFillTheCurve() throws {
        let cube = MeshHandle.cube(size: .one)
        let straight = try CurvePath(line([1, 2, 3], [11, 2, 3]))
        let settings = CurveArraySettings(target: nil, spacing: .fit, gap: 0.3)
        let layout = try cube.curveArrayLayout(on: straight, settings: settings)
        XCTAssertEqual(layout.count, 8)
        let row = try cube.repeating(along: straight, settings: settings, layout: layout, maxTriangles: 1000)
        XCTAssertTrue(row.validate().isValid)
        XCTAssertEqual(row.faceCount, 48)
        close(row.bounds.min, [1, 1.5, 2.5], 1e-9)
        close(row.bounds.max, [11, 2.5, 3.5], 1e-9)

        let loop = try CurvePath(.circle(radius: 2))
        let ring = CurveArraySettings(target: nil, count: 12)
        let mesh = try cube.repeating(along: loop, settings: ring, layout: cube.curveArrayLayout(on: loop, settings: ring), maxTriangles: 1000)
        let points = mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        XCTAssertEqual(points.count, 96)
        let source = cube.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        for copy in 0..<12 {
            let part = points[copy * 8..<copy * 8 + 8]
            let frame = loop.frame(at: loop.length * Double(copy) / 12)
            close(part.reduce(.zero, +) / 8, frame.position, 1e-9)
            for (p, q) in zip(part, source) {
                close(p, frame.position + frame.tangent * q.x + frame.normal * q.y + frame.binormal * q.z, 1e-9)
            }
        }
        XCTAssertThrowsError(try cube.repeating(along: loop, settings: ring, layout: cube.curveArrayLayout(on: loop, settings: ring), maxTriangles: 100))
    }
}
