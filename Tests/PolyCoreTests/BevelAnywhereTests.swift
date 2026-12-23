import PolyCore
import PolyGeometry
import simd
import XCTest

extension MeshHandle {
    func position(_ id: UInt64) -> SIMD3<Double> {
        findVertex(id: id).map { SIMD3($0.position.x, $0.position.y, $0.position.z) } ?? SIMD3(repeating: .nan)
    }

    func loop(_ face: PGFaceRecord) -> [PGCornerRecord] {
        Array(corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)])
    }

    func edges(at vertex: UInt64) -> [UInt64] { edges.filter { $0.v0 == vertex || $0.v1 == vertex }.map(\.id) }

    var totalArea: Double { faces.reduce(0) { $0 + faceArea(faceID: $1.id) } }

    func borderEdges() throws -> [PGEdgeRecord] {
        let ids = Set(try inspect().get().boundaryEdges)
        return edges.filter { ids.contains($0.id) }
    }

    /// Vertices that sit part way along a border edge: the sign of a T-junction.
    func tJunctions() throws -> Int {
        let tolerance = 1e-7 * simd_length(bounds.max - bounds.min)
        var count = 0
        for edge in try borderEdges() {
            let a = position(edge.v0), b = position(edge.v1), span = b - a
            for v in vertices where v.id != edge.v0 && v.id != edge.v1 {
                let p = SIMD3(v.position.x, v.position.y, v.position.z), t = simd_dot(p - a, span) / simd_length_squared(span)
                if t > 1e-6, t < 1 - 1e-6, simd_distance(p, a + span * t) < tolerance { count += 1 }
            }
        }
        return count
    }
}

/// An open or closed fan of triangles around the first vertex.
func fanMesh(sides: Int, height: Double, open: Bool = false) throws -> MeshHandle {
    var points: [SIMD3<Double>] = [[0, height, 0]]
    let sweep = open ? Double.pi : 2 * .pi, count = open ? sides + 1 : sides
    for i in 0..<count {
        let angle = sweep * Double(i) / Double(sides)
        points.append([cos(angle), 0, -sin(angle)])
    }
    let faces = (0..<sides).flatMap { [UInt32(0), UInt32($0 + 1), UInt32(($0 + 1) % count + 1)] }
    return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 3, count: sides),
                                       faceVertexIndices: faces).get().mesh
}

/// A flat hub with spokes, inside a ring of quads. Open wheels are half a disc.
func wheelMesh(sides: Int, open: Bool = false) throws -> MeshHandle {
    var points: [SIMD3<Double>] = [[0, 0, 0]], faces: [[UInt32]] = []
    let count = open ? sides + 1 : sides, sweep = open ? Double.pi : 2 * .pi
    for radius in [0.5, 1.0] {
        for i in 0..<count { let a = sweep * Double(i) / Double(sides); points.append([radius * cos(a), 0, -radius * sin(a)]) }
    }
    for i in 0..<sides {
        let a = UInt32(i + 1), b = UInt32((i + 1) % count + 1), n = UInt32(count)
        faces += [[0, a, b], [a, a + n, b + n, b]]
    }
    return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: faces.map { UInt32($0.count) },
                                       faceVertexIndices: faces.flatMap { $0 }).get().mesh
}

final class BevelAnywhereTests: XCTestCase {
    func testCornersOfFourToEightEdgesCloseWithoutCracks() throws {
        for sides in 4...8 {
            for height in [0.0, 0.3, 1, 3] {
                let mesh = try fanMesh(sides: sides, height: height)
                let hub = mesh.vertices[0].id, border = try mesh.borderEdges().count
                for segments: UInt32 in 1...8 {
                    let label = "\(sides) sides, height \(height), \(segments) segments"
                    let result = try mesh.bevelEdges(edgeIDs: mesh.edges(at: hub), width: 0.08, segments: segments).get()
                    XCTAssertTrue(result.mesh.validate().isValid, label)
                    // Each spoke ends on the rim, so the rim gains its profile and nothing else.
                    XCTAssertEqual(try result.mesh.borderEdges().count, border + sides * Int(segments), label)
                    XCTAssertEqual(try result.mesh.tJunctions(), 0, label)
                    XCTAssertNil(result.mesh.findVertex(id: hub), label)
                    for face in mesh.faces {
                        XCTAssertGreaterThan(simd_dot(result.mesh.faceNormal(faceID: face.id), mesh.faceNormal(faceID: face.id)), 1 - 1e-9, label)
                    }
                    for face in result.mesh.faces { XCTAssertGreaterThan(result.mesh.faceNormal(faceID: face.id).y, -1e-9, label) }
                }
            }
        }
    }

    func testFlatHubInsideASheetKeepsItsArea() throws {
        for sides in 4...8 {
            let mesh = try wheelMesh(sides: sides)
            for segments: UInt32 in 1...8 {
                let result = try mesh.bevelEdges(edgeIDs: mesh.edges(at: mesh.vertices[0].id), width: 0.07, segments: segments).get().mesh
                XCTAssertTrue(result.validate().isValid)
                XCTAssertEqual(result.totalArea, mesh.totalArea, accuracy: 1e-9)
                XCTAssertEqual(try result.tJunctions(), 0)
                XCTAssertTrue(result.faces.allSatisfy { result.faceNormal(faceID: $0.id).y > 0.999999 })
            }
        }
    }

    func testRoundedCornerIsSpherical() throws {
        // Six even sides: the arcs and the dome touch one sphere.
        let mesh = try fanMesh(sides: 6, height: 1)
        let result = try mesh.bevelEdges(edgeIDs: mesh.edges(at: mesh.vertices[0].id), width: 0.1, segments: 8).get().mesh
        let top = try XCTUnwrap(result.vertices.max { $0.position.y < $1.position.y })
        XCTAssertLessThan(top.position.y, 1)
        XCTAssertEqual(top.position.x, 0, accuracy: 1e-9)
        XCTAssertEqual(top.position.z, 0, accuracy: 1e-9)
    }

    func testConeAndGridBevelEveryEdge() throws {
        let cone = MeshHandle.cone(segments: 8)
        let grid = try MeshHandle.cube().subdivideFaces(faceIDs: nil, cuts: 1).get()
        for (name, mesh) in [("cone", cone), ("grid cube", grid), ("sphere", .uvSphere(segments: 8, rings: 6))] {
            for segments: UInt32 in 1...8 {
                let all = mesh.edges.map(\.id)
                let result = try mesh.bevelEdges(edgeIDs: all, width: 0.03, segments: segments).get().mesh
                XCTAssertTrue(result.validate().isValid, name)
                XCTAssertTrue(try result.borderEdges().isEmpty, name)
                XCTAssertEqual(result.vertices.count - result.edges.count + result.faces.count, 2, name)
                XCTAssertGreaterThan(result.signedVolume, mesh.signedVolume * 0.8, name)
                XCTAssertLessThan(result.signedVolume, mesh.signedVolume + 1e-9, name)
                // The modifier reaches the same kernel.
                let modified = try mesh.applyBevel(width: 0.03, segments: segments, filter: .all, angleDegrees: 30).get().mesh
                XCTAssertEqual(BevelBaselineTests.digest(modified), BevelBaselineTests.digest(result), name)
            }
        }
    }

    func testEdgesEndingOnAnOpenBorder() throws {
        let sheet = MeshHandle.plane(width: 4, depth: 3, segX: 4, segZ: 3)
        let border = Set(try sheet.borderEdges().map(\.id))
        let inside = sheet.edges.filter { !border.contains($0.id) }.map(\.id)
        for segments: UInt32 in 1...8 {
            for ids in [[inside[0]], inside] {
                let result = try sheet.bevelEdges(edgeIDs: ids, width: 0.2, segments: segments).get().mesh
                XCTAssertTrue(result.validate().isValid)
                XCTAssertEqual(result.totalArea, 12, accuracy: 1e-9)
                XCTAssertEqual(try result.tJunctions(), 0)
                XCTAssertEqual(result.vertices.count - result.edges.count + result.faces.count, 1)
                XCTAssertTrue(try result.borderEdges().allSatisfy { edge in
                    let a = result.position(edge.v0), b = result.position(edge.v1)
                    return min(2 - abs(a.x), 1.5 - abs(a.z)) < 1e-9 && min(abs(a.x - b.x), abs(a.z - b.z)) < 1e-9
                })
            }
        }
        // A box without a lid: the upright edges end on the rim, which becomes round.
        let cube = MeshHandle.cube()
        let lid = try XCTUnwrap(cube.faces.first { cube.faceNormal(faceID: $0.id).y > 0.9 }?.id)
        let box = try cube.deleteElements(domain: .face, elementIDs: [lid]).get().mesh
        let upright = box.edges.filter { abs(box.position($0.v0).y - box.position($0.v1).y) > 1 }.map(\.id)
        XCTAssertEqual(upright.count, 4)
        let result = try box.bevelEdges(edgeIDs: upright, width: 0.4, segments: 4).get().mesh
        XCTAssertTrue(result.validate().isValid)
        XCTAssertEqual(try result.borderEdges().count, 4 + 4 * 4)
        XCTAssertTrue(try result.borderEdges().allSatisfy { abs(result.position($0.v0).y - 1) + abs(result.position($0.v1).y - 1) < 1e-9 })
        // Several edges meeting at one border point, flat and folded.
        for height in [0.0, 0.5] {
            for sides in 3...6 {
                let half = try height == 0 ? wheelMesh(sides: sides, open: true) : fanMesh(sides: sides, height: height, open: true)
                let open = Set(try half.borderEdges().map(\.id))
                let spokes = half.edges(at: half.vertices[0].id).filter { !open.contains($0) }
                XCTAssertEqual(spokes.count, sides - 1)
                for segments: UInt32 in [1, 3, 8] {
                    let made = try half.bevelEdges(edgeIDs: spokes, width: 0.05, segments: segments).get().mesh
                    XCTAssertTrue(made.validate().isValid)
                    XCTAssertEqual(try made.tJunctions(), 0)
                    if height == 0 { XCTAssertEqual(made.totalArea, half.totalArea, accuracy: 1e-9) }
                }
            }
        }
    }

    func testUnselectedEdgesKeepIdentityAndMarks() throws {
        let flags = UInt32(PG_EDGE_SEAM.rawValue | PG_EDGE_SHARP.rawValue)
        for mesh in [MeshHandle.cube(), try fanMesh(sides: 6, height: 0.5), .plane(segX: 3, segZ: 3)] {
            let border = Set(try mesh.borderEdges().map(\.id))
            let picked = try XCTUnwrap(mesh.edges.first { !border.contains($0.id) }?.id)
            let others = mesh.edges.map(\.id).filter { $0 != picked }
            var marked = try mesh.setEdgeFlags(edgeIDs: others, setFlags: flags, clearFlags: 0).get().mesh
            marked = try marked.settingCreases(edgeIDs: others, weights: others.indices.map { Float($0 % 4) / 4 })
            let before = Dictionary(uniqueKeysWithValues: marked.edges.map { ($0.id, $0.flags) })
            let result = try marked.bevelEdges(edgeIDs: [picked], width: 0.1, segments: 2).get().mesh
            for id in others { XCTAssertEqual(result.findEdge(id: id)?.flags, before[id]) }
        }
    }

    func testMaterialsAndEveryLayerSurviveNewCorners() throws {
        var mesh = try fanMesh(sides: 5, height: 0.6)
        mesh = try mesh.setFaceAttributes(faceIDs: [mesh.faces[2].id], materialSlot: 3).get().mesh
        let uv = mesh.corners.indices.map { SIMD2(Float($0) / 20, Float($0 % 3) / 3) }
        let paint = mesh.corners.indices.map { SIMD4(Float($0) / 20, 0.5, 0.25, 1) }
        mesh = try mesh.addingUVLayer(name: "Decal", coordinates: uv).addingColorLayer(name: "Tint", colors: paint)
        for segments: UInt32 in [1, 4] {
            let result = try mesh.bevelEdges(edgeIDs: mesh.edges(at: mesh.vertices[0].id), width: 0.05, segments: segments).get().mesh
            XCTAssertEqual(result.uvLayers.map(\.name), mesh.uvLayers.map(\.name))
            XCTAssertEqual(Array(try XCTUnwrap(result.uvCoordinates(layerID: 1)).prefix(15)), uv)
            XCTAssertEqual(Array(try XCTUnwrap(result.cornerColors(layerID: 0)).prefix(15)), paint)
            XCTAssertEqual(result.findFace(id: mesh.faces[2].id)?.materialSlot, 3)
        }
    }

    func testTooWideNamesThePlaceAndAWidthThatWorks() throws {
        let sheet = MeshHandle.plane(segX: 3, segZ: 3), border = Set(try sheet.borderEdges().map(\.id))
        let cube = MeshHandle.cube(), cone = MeshHandle.cone(segments: 6), fan = try fanMesh(sides: 8, height: 1)
        let cases: [(MeshHandle, [UInt64], Double)] = [
            (cube, cube.edges.map(\.id), 1.5),
            (fan, fan.edges.map(\.id), 0.9),
            (cone, cone.edges.map(\.id), 5),
            (sheet, sheet.edges.map(\.id), 2),
        ]
        for (mesh, all, width) in cases {
            let edges = Set(try mesh.borderEdges().map(\.id)), ids = all.filter { !edges.contains($0) }
            let hash = mesh.contentHashHex
            guard case .failure(.geometryFailure(_, let message, let details)) = mesh.bevelEdges(edgeIDs: ids, width: width, segments: 3)
            else { return XCTFail("A bevel this wide should be refused") }
            XCTAssertNotNil(details.first?.targetEntity)
            let words = message.components(separatedBy: "The largest width that works is ")
            XCTAssertEqual(words.count, 2, message)
            let limit = try XCTUnwrap(words.last?.split(separator: " ").first.flatMap { Double($0) }, message)
            XCTAssertLessThan(limit, width)
            XCTAssertTrue(try mesh.bevelEdges(edgeIDs: ids, width: limit, segments: 3).get().mesh.validate().isValid, message)
            XCTAssertThrowsError(try mesh.bevelEdges(edgeIDs: ids, width: limit * 1.1, segments: 3).get(), message)
            XCTAssertEqual(mesh.contentHashHex, hash)
        }
        XCTAssertThrowsError(try sheet.bevelEdges(edgeIDs: [try XCTUnwrap(border.first)], width: 0.1).get()) {
            XCTAssertTrue($0.localizedDescription.contains("between two faces"), $0.localizedDescription)
        }
    }

    func testRandomSelections() throws {
        var random = SeededRandom(5), tried = 0, made = 0
        var refusals: [String: Int] = [:]
        for (name, mesh) in try BevelBaselineTests.sources() + [("open sheet", .plane(segX: 5, segZ: 4)), ("wheel", wheelMesh(sides: 5))] {
            let border = Set(try mesh.borderEdges().map(\.id)), inside = mesh.edges.filter { !border.contains($0.id) }.map(\.id)
            let shortest = try XCTUnwrap(mesh.edges.map { mesh.edgeLength(edgeID: $0.id) }.min())
            let flat = name == "open sheet"
            for round in 0..<40 {
                let share = [0.1, 0.4, 0.8, 1][round % 4]
                let ids = inside.filter { _ in random.unit() < share }
                guard !ids.isEmpty else { continue }
                tried += 1
                switch mesh.bevelEdges(edgeIDs: ids, width: shortest * (0.02 + 0.2 * random.unit()), segments: UInt32(round % 8 + 1)) {
                case .success(let result):
                    made += 1
                    XCTAssertTrue(result.mesh.validate().isValid, "\(name) \(round)")
                    XCTAssertEqual(mesh.vertices.count - mesh.edges.count + mesh.faces.count,
                                   result.mesh.vertices.count - result.mesh.edges.count + result.mesh.faces.count, "\(name) \(round)")
                    if border.isEmpty { XCTAssertTrue(try result.mesh.borderEdges().isEmpty, "\(name) \(round)") }
                    if flat { XCTAssertEqual(result.mesh.totalArea, mesh.totalArea, accuracy: 1e-9, "\(name) \(round)") }
                    for face in mesh.faces {
                        XCTAssertGreaterThan(simd_dot(result.mesh.faceNormal(faceID: face.id), mesh.faceNormal(faceID: face.id)), 0, "\(name) \(round)")
                    }
                case .failure(let error):
                    guard case .geometryFailure(_, _, let details) = error, let place = details.first?.targetEntity.flatMap({ UInt64($0) }) else {
                        XCTFail("No place named: \(error)"); continue
                    }
                    XCTAssertTrue(mesh.findEdge(id: place) != nil || mesh.findVertex(id: place) != nil || mesh.findFace(id: place) != nil)
                    refusals["\(name): \(error.localizedDescription)", default: 0] += 1
                }
            }
        }
        print("bevels made \(made) of \(tried)", refusals.map { "\($0.value) x \($0.key)" }.sorted().joined(separator: "\n"))
        XCTAssertGreaterThan(Double(made), Double(tried) * 0.85)
    }
}
