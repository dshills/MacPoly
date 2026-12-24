import PolyGeometry
import XCTest
import simd
@testable import PolyCore

/// How the corners of a bevel look, not only whether they close.
final class BevelCornerTests: XCTestCase {
    private typealias Point = SIMD3<Double>

    private func solid(_ points: [Point], _ faces: [[UInt32]]) throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0 }).get().mesh
    }

    private func box(_ move: (Point) -> Point) throws -> MeshHandle {
        let cube = MeshHandle.cube(), index = Dictionary(uniqueKeysWithValues: cube.vertices.enumerated().map { ($1.id, UInt32($0)) })
        return try solid(cube.vertices.map { move(Point(pgVec3d: $0.position)) }, cube.faces.map { cube.loop($0).map { index[$0.vertexID]! } })
    }

    /// A point over a base of `sides` corners.
    private func pyramid(_ sides: Int, height: Double) throws -> MeshHandle {
        let ring = (0..<sides).map { i in Point(cos(2 * .pi * Double(i) / Double(sides)), 0, -sin(2 * .pi * Double(i) / Double(sides))) }
        let around = (0..<sides).map { [UInt32(0), UInt32($0 + 1), UInt32(($0 + 1) % sides + 1)] }
        return try solid([[0, height, 0]] + ring, around + [(0..<sides).reversed().map { UInt32($0 + 1) }])
    }

    private struct Look {
        var open = 0
        /// How far a point lies outside the solid that was beveled.
        var outside = 0.0
        /// The deepest fold in degrees between two faces that should bulge.
        var notch = 0.0
        var faces = 0
    }

    private func look(_ made: MeshHandle, from start: MeshHandle) -> Look {
        var look = Look()
        let place = Dictionary(uniqueKeysWithValues: made.vertices.map { ($0.id, Point(pgVec3d: $0.position)) })
        for face in start.faces {
            let normal = start.faceNormal(faceID: face.id), origin = start.position(start.loop(face)[0].vertexID)
            for point in place.values { look.outside = max(look.outside, simd_dot(normal, point - origin)) }
        }
        var loops: [[Point]] = [], sides: [UInt64: [Int]] = [:]
        for face in made.faces {
            let loop = made.loop(face)
            for corner in loop { sides[corner.edgeID, default: []].append(loops.count) }
            loops.append(loop.map { place[$0.vertexID]! })
        }
        let normals = loops.map { loop in simd_normalize(loop.indices.reduce(Point.zero) { $0 + simd_cross(loop[$1], loop[($1 + 1) % loop.count]) }) }
        for pair in sides.values {
            guard pair.count == 2 else { look.open += 1; continue }
            for (a, b) in [(pair[0], pair[1]), (pair[1], pair[0])] {
                let middle = loops[b].reduce(.zero, +) / Double(loops[b].count)
                guard simd_dot(normals[a], middle - loops[a][0]) > 1e-7 else { continue }
                look.notch = max(look.notch, acos(min(1, max(-1, simd_dot(normals[a], normals[b])))) * 180 / .pi)
            }
        }
        look.faces = made.faces.count
        return look
    }

    private func bevel(_ mesh: MeshHandle, _ width: Double, _ segments: UInt32, _ profile: Double, _ corner: MeshBevelCorner) throws -> MeshHandle {
        let made = try mesh.bevel(.edge, ids: mesh.edges.map(\.id), width: width, segments: segments, profile: profile, corner: corner).result.mesh
        XCTAssertTrue(made.validate().isValid)
        return made
    }

    /// The default bevel of a cube has corners that are part of a sphere.
    func testRoundCornersLieOnASphere() throws {
        let cube = MeshHandle.cube()
        for width in [0.05, 0.3, 0.5, 0.9] { for segments: UInt32 in [2, 3, 4, 5, 8, 12] {
            let hand = try bevel(cube, width, segments, 0.5, .smooth)
            let modifier = try cube.applyBevel(width: width, segments: segments, filter: .all, angleDegrees: 30, shape: .init()).get().mesh
            for made in [hand, modifier] {
                var inside = 0
                for vertex in made.vertices {
                    let past = simd_abs(Point(pgVec3d: vertex.position)) - Point(repeating: 1 - width)
                    guard past.min() > -1e-9 else { continue }
                    inside += 1
                    XCTAssertEqual(simd_length(past), width, accuracy: 1e-9, "width \(width), segments \(segments)")
                }
                XCTAssertEqual(inside, 8 * Int((segments + 1) * (segments + 2) / 2))
                let look = look(made, from: cube)
                XCTAssertEqual(look.open, 0)
                XCTAssertLessThan(look.notch, 0.01, "width \(width), segments \(segments)")
            }
        } }
    }

    func testBoxCornersHaveNoNotchesOrSpikes() throws {
        for (name, start) in [("cube", MeshHandle.cube()), ("slab", try box { $0 * [1, 0.6, 0.8] })] {
            for corner in MeshBevelCorner.allCases { for profile in [0.3, 0.4, 0.5, 0.6, 0.75, 0.9, 1] { for segments: UInt32 in [1, 2, 3, 4, 5, 8] { for width in [0.4] {
                let look = look(try bevel(start, width, segments, profile, corner), from: start), what = "\(name) \(corner) \(profile) \(segments) \(width)"
                XCTAssertEqual(look.open, 0, what)
                XCTAssertLessThan(look.outside, 1e-9, what)
                XCTAssertLessThan(look.notch, 2, what)
            } } } }
        }
    }

    /// Slanted corners, and corners of four to six edges.
    func testOtherCornersStayInsideAndSmooth() throws {
        for (name, start) in [("slanted", try box { $0 + [0.5 * $0.y, 0, 0.3 * $0.y] }), ("tetra", try pyramid(3, height: 1.4)),
                              ("pyramid4", try pyramid(4, height: 1)), ("pyramid6", try pyramid(6, height: 1.5))] {
            for corner in MeshBevelCorner.allCases { for profile in [0.4, 0.5, 0.6, 0.7, 0.75, 0.9] { for segments: UInt32 in [2, 3, 4, 5, 8] { for width in [0.2] {
                let what = "\(name) \(corner) \(profile) \(segments) \(width)"
                guard let made = try? bevel(start, width, segments, profile, corner) else { XCTFail("\(what) is refused"); continue }
                let look = look(made, from: start)
                XCTAssertEqual(look.open, 0, what)
                XCTAssertLessThan(look.outside, 1e-3 * width, what)
                XCTAssertLessThan(look.notch, 12, what)
            } } } }
        }
    }

    func testEdgesOfDifferentWidthsMeetInsideTheCube() throws {
        let cube = MeshHandle.cube()
        let start = try cube.settingBevelWeights(edgeIDs: cube.edges.map(\.id), weights: cube.edges.indices.map { [1, 0.5, 0.75][$0 % 3] })
        for corner in MeshBevelCorner.allCases { for profile in [0.4, 0.5, 0.75, 0.9] { for segments: UInt32 in [2, 3, 5, 8] {
            let what = "\(corner) \(profile) \(segments)"
            guard case .success((let made, _)) = start.applyBevel(width: 0.4, segments: segments, filter: .weight, angleDegrees: 30,
                                                                  shape: .init(profile: profile, corner: corner)) else { XCTFail("\(what) is refused"); continue }
            let look = look(made, from: start)
            XCTAssertTrue(made.validate().isValid, what)
            XCTAssertEqual(look.open, 0, what)
            XCTAssertLessThan(look.outside, 1e-9, what)
            XCTAssertLessThan(look.notch, corner == .smooth ? 12 : 5, what)
        } } }
    }

    /// A pointed corner is only the strips themselves, and a flat one adds one face.
    func testPointAndFlatCornersAreMadeOfPlainFacets() throws {
        let cube = MeshHandle.cube()
        XCTAssertEqual(try bevel(cube, 0.4, 4, 0.5, .point).faces.count, 6 + 12 * 4 + 8 * 3 * 4)
        XCTAssertEqual(try bevel(cube, 0.4, 4, 0.5, .flat).faces.count, 6 + 12 * 4 + 8 * (3 * 4 + 1))
    }

    /// Bevels from earlier projects keep their exact corners until another choice is made.
    func testEarlierBevelsKeepTheirCorners() throws {
        let cube = MeshHandle.cube()
        let before = try cube.applyBevel(width: 0.3, segments: 4, filter: .all, angleDegrees: 30).get().mesh
        XCTAssertEqual(try cube.applyBevel(width: 0.3, segments: 4, filter: .all, angleDegrees: 30, shape: .earlier).get().mesh.contentHashData, before.contentHashData)
        XCTAssertNotEqual(try cube.applyBevel(width: 0.3, segments: 4, filter: .all, angleDegrees: 30, shape: .init()).get().mesh.contentHashData, before.contentHashData)
        var shape = BevelShape.earlier
        shape.profile = 0.5
        XCTAssertTrue(shape.earlierCorners)
        shape.profile = 0.6
        XCTAssertFalse(shape.earlierCorners)
        for shape in [BevelShape(), .earlier] { XCTAssertEqual(try JSONDecoder().decode(BevelShape.self, from: JSONEncoder().encode(shape)), shape) }
    }

    /// Nobody should have to guess why a corner looks different from the choice.
    func testCornersThatDifferFromTheChoiceSaySo() throws {
        func notes(_ mesh: MeshHandle, _ profile: Double, _ corner: MeshBevelCorner) throws -> [String] {
            try mesh.bevel(.edge, ids: mesh.edges.map(\.id), width: 0.2, segments: 8, profile: profile, corner: corner).result.notes
        }
        for corner in MeshBevelCorner.allCases { for profile in [0.1, 0.5, 0.9, 1] {
            XCTAssertEqual(try notes(.cube(), profile, corner), [], "\(corner) \(profile)")
        } }
        let tetra = try pyramid(3, height: 1.4)
        XCTAssertEqual(try notes(tetra, 0.5, .smooth), [])
        XCTAssertTrue(try XCTUnwrap(notes(tetra, 0.9, .smooth).first).hasPrefix("4 corners are cut straight"))
        for corner in MeshBevelCorner.allCases {
            XCTAssertEqual(try notes(tetra, 0.05, corner), ["4 corners are less hollow, because they are too sharp for this profile."], "\(corner)")
            XCTAssertEqual(try notes(tetra, 0.2, corner), [], "\(corner)")
        }
        let modifier = try tetra.applyBevel(width: 0.2, segments: 8, filter: .all, angleDegrees: 30, shape: .init(profile: 0.9)).get()
        XCTAssertEqual(modifier.diagnostics.map(\.severity), [.info])
    }

    /// How many triangles cut through another one.
    private func cuts(_ made: MeshHandle) -> Int {
        let place = Dictionary(uniqueKeysWithValues: made.vertices.map { ($0.id, Point(pgVec3d: $0.position)) })
        var tris: [(ids: [UInt64], p: [Point], lo: Point, hi: Point)] = []
        for face in made.faces {
            let l = made.loop(face).map(\.vertexID)
            for i in 1..<(l.count - 1) {
                let ids = [l[0], l[i], l[i + 1]], p = ids.map { place[$0]! }
                tris.append((ids, p, simd_min(p[0], simd_min(p[1], p[2])), simd_max(p[0], simd_max(p[1], p[2]))))
            }
        }
        func hits(_ a: Point, _ b: Point, _ t: [Point]) -> Bool {
            let d = b - a, e1 = t[1] - t[0], e2 = t[2] - t[0], h = simd_cross(d, e2), det = simd_dot(e1, h)
            guard abs(det) > 1e-12 else { return false }
            let s = a - t[0], u = simd_dot(s, h) / det, q = simd_cross(s, e1), v = simd_dot(d, q) / det, w = simd_dot(e2, q) / det
            return u > 1e-3 && v > 1e-3 && u + v < 0.999 && w > 1e-3 && w < 0.999
        }
        var count = 0
        for i in tris.indices { for j in tris.indices where i != j {
            guard all(tris[i].lo .<= tris[j].hi), all(tris[j].lo .<= tris[i].hi) else { continue }
            for k in 0..<3 {
                let a = tris[i].ids[k], b = tris[i].ids[(k + 1) % 3]
                if tris[j].ids.contains(a) || tris[j].ids.contains(b) { continue }
                if hits(tris[i].p[k], tris[i].p[(k + 1) % 3], tris[j].p) { count += 1; break }
            }
        } }
        return count
    }

    /// Hollow curves stop before they reach past each other, so no corner folds through itself.
    func testHollowCornersDoNotFold() throws {
        let cube = MeshHandle.cube()
        let mixed = try cube.settingBevelWeights(edgeIDs: cube.edges.map(\.id), weights: cube.edges.indices.map { [1, 0.5, 0.75][$0 % 3] })
        for (name, start) in [("cube", cube), ("mixed", mixed), ("slanted", try box { $0 + [0.5 * $0.y, 0, 0.3 * $0.y] }), ("tetra", try pyramid(3, height: 1.4)),
                              ("pyramid4", try pyramid(4, height: 1)), ("pyramid6", try pyramid(6, height: 1.5))] {
            for corner in MeshBevelCorner.allCases { for profile in [0.02, 0.12] { for segments: UInt32 in [3, 6] {
                let what = "\(name) \(corner) \(profile) \(segments)"
                let made = try start.applyBevel(width: name == "mixed" ? 0.4 : 0.2, segments: segments, filter: name == "mixed" ? .weight : .all, angleDegrees: 30,
                                                shape: .init(profile: profile, corner: corner)).get()
                let look = look(made.mesh, from: start)
                XCTAssertEqual(look.open, 0, what)
                XCTAssertLessThan(look.outside, 1e-4, what)
                XCTAssertEqual(cuts(made.mesh), 0, what)
                if name == "cube" { XCTAssertEqual(made.diagnostics.map(\.message), [], what) }
            } } }
        }
    }

    /// Strips of different widths cross where they really do, so Point and Flat stay clean up to about two to one.
    func testUnevenWidthsLeaveNoNotches() throws {
        let slanted = try box { $0 + [0.5 * $0.y, 0, 0.3 * $0.y] }
        for (name, start) in [("cube", MeshHandle.cube()), ("slanted", slanted), ("tetra", try pyramid(3, height: 1.4))] {
            for weights in [[1, 0.8, 0.9], [1, 0.5, 0.75]] as [[Float]] {
                let mixed = try start.settingBevelWeights(edgeIDs: start.edges.map(\.id), weights: start.edges.indices.map { weights[$0 % 3] })
                for corner in [MeshBevelCorner.point, .flat] { for profile in [0.4, 0.5, 0.75, 0.9] { for segments: UInt32 in [3, 8] {
                    let what = "\(name) \(weights) \(corner) \(profile) \(segments)"
                    let made = try mixed.applyBevel(width: 0.2, segments: segments, filter: .weight, angleDegrees: 30, shape: .init(profile: profile, corner: corner)).get()
                    XCTAssertEqual(made.diagnostics.map(\.message), [], what)
                    XCTAssertLessThan(look(made.mesh, from: mixed).notch, 8, what)
                } } }
            }
        }
        // Very uneven widths may look rougher, but they are never refused.
        for weights in [[1, 1, 0.3], [0.3, 0.3, 1], [1, 0.1, 0.5]] as [[Float]] { for start in [MeshHandle.cube(), slanted, try pyramid(4, height: 1)] {
            let mixed = try start.settingBevelWeights(edgeIDs: start.edges.map(\.id), weights: start.edges.indices.map { weights[$0 % 3] })
            for corner in MeshBevelCorner.allCases { for profile in [0.4, 0.75, 0.9] {
                let made = try mixed.applyBevel(width: 0.2, segments: 8, filter: .weight, angleDegrees: 30, shape: .init(profile: profile, corner: corner)).get()
                XCTAssertTrue(made.mesh.validate().isValid, "\(weights) \(corner) \(profile)")
            } }
        } }
    }
}
