@testable import PolyCore
import PolyGeometry
import simd
import XCTest

final class KnifePathTests: XCTestCase {
    /// A flat face given as an outline in the XZ plane, seen from above.
    private func sheet(_ outline: [SIMD2<Double>]) throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: outline.map { SIMD3($0.x, 0, -$0.y) }, faceCornerCounts: [UInt32(outline.count)],
                                    faceVertexIndices: outline.indices.map(UInt32.init)).get().mesh
    }

    private func grid(_ n: Int, height: (Double, Double) -> Double = { _, _ in 0 }) throws -> MeshHandle {
        var points: [SIMD3<Double>] = [], faces: [UInt32] = []
        for j in 0...n { for i in 0...n {
            let x = Double(i) / Double(n) * 2 - 1, y = Double(j) / Double(n) * 2 - 1
            points.append([x, height(x, y), -y])
        } }
        for j in 0..<n { for i in 0..<n {
            let a = UInt32(j * (n + 1) + i), up = UInt32(n + 1)
            faces += [a, a + 1, a + 1 + up, a + up]
        } }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: n * n), faceVertexIndices: faces).get().mesh
    }

    private func edge(_ mesh: MeshHandle, _ a: Int, _ b: Int) throws -> UInt64 {
        let ids = Set([mesh.vertices[a].id, mesh.vertices[b].id])
        return try XCTUnwrap(mesh.edges.first { Set([$0.v0, $0.v1]) == ids }?.id)
    }

    /// Every cut must keep a valid mesh without cracks, T-junctions or flipped faces.
    private func check(_ before: MeshHandle, _ result: MeshEditResult, flat: Bool = true, _ label: String,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let after = result.mesh, report = try after.inspect().get()
        XCTAssertTrue(report.isValid, label, file: file, line: line)
        XCTAssertEqual(report.isWatertight, try before.inspect().get().isWatertight, label, file: file, line: line)
        XCTAssertEqual(try after.tJunctions(), 0, label, file: file, line: line)
        if flat { XCTAssertEqual(after.totalArea, before.totalArea, accuracy: 1e-9 * max(1, before.totalArea), label, file: file, line: line) }
        // Border length cannot change: a crack would add to it.
        func length(_ m: MeshHandle) throws -> Double { try m.borderEdges().reduce(0) { $0 + simd_distance(m.position($1.v0), m.position($1.v1)) } }
        XCTAssertEqual(try length(after), try length(before), accuracy: 1e-9, label, file: file, line: line)
        for v in before.vertices { XCTAssertEqual(after.position(v.id), before.position(v.id), label, file: file, line: line) }
        for f in before.faces {
            XCTAssertNotNil(after.findFace(id: f.id), label, file: file, line: line)
            XCTAssertGreaterThan(simd_dot(after.faceNormal(faceID: f.id), before.faceNormal(faceID: f.id)), 0, label, file: file, line: line)
        }
        let edges = Set(after.edges.map(\.id))
        XCTAssertTrue(result.remap.selectedResult.allSatisfy(edges.contains), label, file: file, line: line)
    }

    func testEdgeToEdgeAndCornerToCorner() throws {
        let mesh = try sheet([[0, 0], [2, 0], [2, 1], [0, 1]]), face = mesh.faces[0].id
        let bottom = try edge(mesh, 0, 1), top = try edge(mesh, 2, 3)
        let across = try mesh.cut(along: mesh.knifePath([.edge(bottom, fraction: 0.25), .edge(top, fraction: 0.5)])).get()
        try check(mesh, across, "edge to edge")
        XCTAssertEqual(across.mesh.faceCount, 2)
        XCTAssertEqual(across.remap.selectedResult.count, 1)
        XCTAssertEqual(across.remap.createdVertices.count, 2)
        let corner = try mesh.cut(along: mesh.knifePath([.vertex(mesh.vertices[0].id), .vertex(mesh.vertices[2].id)])).get()
        try check(mesh, corner, "corner to corner")
        XCTAssertEqual(corner.mesh.faceCount, 2)
        XCTAssertTrue(corner.remap.createdVertices.isEmpty)
        XCTAssertNotNil(corner.mesh.findFace(id: face))
    }

    func testCutThatEndsInsideAFaceIsJoinedToACorner() throws {
        let mesh = try sheet([[0, 0], [2, 0], [2, 1], [0, 1]]), face = mesh.faces[0].id
        let bottom = try edge(mesh, 0, 1)
        let result = try mesh.cut(along: mesh.knifePath([.edge(bottom, fraction: 0.5), .face(face, [1.2, 0, -0.6])])).get()
        try check(mesh, result, "open end")
        XCTAssertEqual(result.mesh.faceCount, 2)
        XCTAssertEqual(result.remap.selectedResult.count, 1)
        XCTAssertEqual(result.remap.createdEdges.count, 3) // the split half, the cut and the joining edge
        // Both ends inside.
        let floating = try mesh.cut(along: mesh.knifePath([.face(face, [0.6, 0, -0.5]), .face(face, [1.4, 0, -0.5])])).get()
        try check(mesh, floating, "both ends open")
        XCTAssertEqual(floating.mesh.faceCount, 2)
        XCTAssertEqual(floating.remap.selectedResult.count, 1)
    }

    func testClosedLoopInsideOneFaceGetsTwoJoiningEdges() throws {
        let mesh = try sheet([[0, 0], [2, 0], [2, 1], [0, 1]]), face = mesh.faces[0].id
        for sides in 3...12 {
            let ring = (0..<sides).map { i -> KnifePoint in
                let a = 2 * Double.pi * Double(i) / Double(sides)
                return .face(face, [1 + 0.3 * cos(a), 0, -0.5 - 0.3 * sin(a)])
            }
            let result = try mesh.cut(along: mesh.knifePath(ring, closed: true)).get()
            try check(mesh, result, "\(sides) sided loop")
            XCTAssertEqual(result.mesh.faceCount, 3)
            XCTAssertEqual(result.remap.selectedResult.count, sides)
            XCTAssertEqual(result.remap.createdEdges.count, sides + 2)
        }
    }

    func testCutsThatCrossOverlapAndRepeat() throws {
        let mesh = try sheet([[0, 0], [2, 0], [2, 2], [0, 2]]), face = mesh.faces[0].id
        let sides = try [edge(mesh, 0, 1), edge(mesh, 1, 2), edge(mesh, 2, 3), edge(mesh, 3, 0)]
        let vertical = try mesh.knifePath([.edge(sides[0], fraction: 0.5), .edge(sides[2], fraction: 0.5)])
        let level = try mesh.knifePath([.edge(sides[1], fraction: 0.5), .edge(sides[3], fraction: 0.5)])
        let cross = try mesh.cut(along: vertical + level + vertical).get()
        try check(mesh, cross, "crossing")
        XCTAssertEqual(cross.mesh.faceCount, 4)
        XCTAssertEqual(cross.remap.selectedResult.count, 4)
        // Two lines over one face, and a figure of eight.
        let twice = try mesh.cut(along: mesh.knifePath([.edge(sides[0], fraction: 0.3), .edge(sides[2], fraction: 0.7)])
            + mesh.knifePath([.edge(sides[0], fraction: 0.7), .edge(sides[2], fraction: 0.3)])).get()
        try check(mesh, twice, "twice")
        XCTAssertEqual(twice.mesh.faceCount, 3)
        let eight = try mesh.cut(along: mesh.knifePath([[0.5, 0.5], [1.5, 1.5], [1.5, 0.5], [0.5, 1.5]].map { (p: SIMD2<Double>) in
            .face(face, [p.x, 0, -p.y])
        }, closed: true)).get()
        try check(mesh, eight, "figure of eight")
        XCTAssertGreaterThanOrEqual(eight.mesh.faceCount, 4)
    }

    /// A cut may start or end part way along an earlier cut, in either order.
    func testCutsThatMeetPartWayAlongAnother() throws {
        let mesh = try sheet([[0, 0], [2, 0], [2, 2], [0, 2]]), face = mesh.faces[0].id
        let low = try edge(mesh, 0, 1), right = try edge(mesh, 1, 2), high = try edge(mesh, 2, 3)
        let across = try mesh.knifePath([.edge(low, fraction: 0.5), .edge(high, fraction: 0.5)])
        let branch = try mesh.knifePath([.face(face, [1, 0, -0.6]), .edge(right, fraction: 0.3)])
        for (label, path) in [("branch last", across + branch), ("branch first", branch + across)] {
            let result = try mesh.cut(along: path).get()
            try check(mesh, result, label)
            XCTAssertEqual(result.mesh.faceCount, 3, label)
            XCTAssertEqual(result.remap.selectedResult.count, 3, label)
            XCTAssertEqual(result.remap.createdEdges.count, 6, "\(label): three halves of split sides and no joining edge")
        }
        // Slanted, so that the meeting point is rounded.
        let slope = try mesh.knifePath([.edge(low, fraction: 0.21), .edge(high, fraction: 0.37)])
        let a = SIMD3(0.42, 0, 0), b = SIMD3(1.26, 0, -2.0), meet = a + (b - a) * 0.3137
        let result = try mesh.cut(along: slope + mesh.knifePath([.face(face, meet), .edge(right, fraction: 0.71)])).get()
        try check(mesh, result, "slanted")
        XCTAssertEqual(result.mesh.faceCount, 3)
        XCTAssertEqual(result.remap.selectedResult.count, 3)
    }

    func testConcaveFaces() throws {
        // A U shape. The line from arm to arm leaves the face, so the trace cuts each arm.
        let mesh = try sheet([[0, 0], [3, 0], [3, 2], [2, 2], [2, 1], [1, 1], [1, 2], [0, 2]])
        let left = try edge(mesh, 7, 0), right = try edge(mesh, 1, 2)
        let segments = try mesh.traceCut(from: .edge(left, fraction: 0.25), to: .edge(right, fraction: 0.75), eye: .direction([0, -1, 0]))
        XCTAssertEqual(segments.count, 2)
        let result = try mesh.cut(along: segments).get()
        try check(mesh, result, "U shape")
        XCTAssertEqual(result.mesh.faceCount, 3)
        // Given as one straight cut it is refused with a place and a reason.
        guard case .failure(let error) = mesh.cut(along: try mesh.knifePath([.edge(left, fraction: 0.25), .edge(right, fraction: 0.75)])) else {
            return XCTFail("A cut left its face")
        }
        XCTAssertTrue(error.localizedDescription.contains("face \(mesh.faces[0].id)"), error.localizedDescription)
        // An end in one arm joins without leaving the shape.
        let open = try mesh.cut(along: mesh.knifePath([.edge(right, fraction: 0.8), .face(mesh.faces[0].id, [2.4, 0, -1.5])])).get()
        try check(mesh, open, "open end in an arm")
    }

    func testCutAlongAnExistingEdgeAndThroughAVertex() throws {
        let mesh = try grid(4)
        let ids = mesh.vertices.map(\.id)
        // Straight along a row of edges: nothing to cut.
        let along = try mesh.traceCut(from: .vertex(ids[10]), to: .vertex(ids[14]), eye: .direction([0, -1, 0]))
        XCTAssertEqual(along.count, 4)
        XCTAssertTrue(along.allSatisfy { $0.faceID == nil })
        guard case .failure = mesh.cut(along: along) else { return XCTFail("Nothing was cut") }
        // Part of an edge, then into a face: the edge is split and stays selected.
        let edge = try edge(mesh, 11, 12), start = mesh.position(ids[11])
        let mixed = try mesh.traceCut(from: .vertex(ids[11]), to: .edge(edge, fraction: 0.5), eye: .direction([0, -1, 0]))
        let end = KnifePoint.edge(edge, fraction: 0.5)
        let into = try mesh.traceCut(from: end, to: .vertex(ids[17]), eye: .direction([0, -1, 0]))
        let result = try mesh.cut(along: mixed + into).get()
        try check(mesh, result, "along, then across")
        XCTAssertEqual(result.remap.selectedResult.count, 2)
        // A diagonal passes through the middle vertices without making new ones.
        let diagonal = try mesh.cut(along: mesh.traceCut(from: .vertex(ids[0]), to: .vertex(ids[24]), eye: .direction([0, -1, 0]))).get()
        try check(mesh, diagonal, "diagonal")
        XCTAssertEqual(diagonal.mesh.vertexCount, mesh.vertexCount)
        XCTAssertEqual(diagonal.mesh.faceCount, 20)
        XCTAssertEqual(start, diagonal.mesh.position(ids[11]))
    }

    func testVisibleAndThroughCutsOfACube() throws {
        let mesh = MeshHandle.cube()
        let top = try XCTUnwrap(mesh.faces.first { mesh.faceNormal(faceID: $0.id).y > 0.9 }).id, y = mesh.bounds.max.y
        let from = KnifePoint.face(top, [-0.2, y, 0.1]), to = KnifePoint.face(top, [0.3, y, 0.1])
        for eye in [KnifeEye.direction([0, -1, 0]), .position([0.1, y + 3, 0.4])] {
            let visible = try mesh.traceCut(from: from, to: to, eye: eye)
            XCTAssertEqual(visible.count, 1)
            let through = try mesh.traceCut(from: from, to: to, eye: eye, through: true)
            XCTAssertEqual(through.count, 2)
            let result = try mesh.cut(along: through).get()
            try check(mesh, result, "through")
            XCTAssertEqual(result.mesh.signedVolume, mesh.signedVolume, accuracy: 1e-9)
        }
        // Around the whole cube: from one side edge to the other, through.
        let edges = mesh.edges.filter { let a = mesh.position($0.v0), b = mesh.position($0.v1); return a.y > 0 && b.y > 0 && abs(a.z - b.z) > 0.1 }
        XCTAssertEqual(edges.count, 2)
        let ring = try mesh.cut(along: mesh.traceCut(from: .edge(edges[0].id, fraction: 0.5), to: .edge(edges[1].id, fraction: 0.5),
                                                     eye: .direction([0, -1, 0]), through: true)).get()
        try check(mesh, ring, "ring")
        XCTAssertEqual(ring.mesh.signedVolume, mesh.signedVolume, accuracy: 1e-9)
        // Points on opposite sides cannot be joined by a visible line.
        let bottom = try XCTUnwrap(mesh.faces.first { mesh.faceNormal(faceID: $0.id).y < -0.9 }).id
        XCTAssertThrowsError(try mesh.traceCut(from: from, to: .face(bottom, [0.3, -y, 0.1]), eye: .direction([0, -1, 0.0001])))
    }

    func testMapsColorsMarksAndMaterialsSurvive() throws {
        var mesh = try sheet([[0, 0], [2, 0], [2, 1], [0, 1]])
        let face = mesh.faces[0].id, bottom = try edge(mesh, 0, 1), top = try edge(mesh, 2, 3)
        mesh = try mesh.setFaceAttributes(faceIDs: [face], materialSlot: 3).get().mesh
        mesh = try mesh.uvProjectPlanar(axis: .y).get().mesh
        // The second map and the paint follow the position, so that every new corner can be checked.
        let places = mesh.corners.map { mesh.position($0.vertexID) }
        mesh = try mesh.addingUVLayer(name: "Decal", coordinates: places.map { SIMD2(Float($0.x / 4), Float(-$0.z / 4)) })
            .addingColorLayer(name: "Tint", colors: places.map { SIMD4(Float($0.x / 2), Float(-$0.z), 0.25, 1) })
        let base = mesh.corners.map { SIMD2($0.uv.x, $0.uv.y) }
        let flags = UInt32(PG_EDGE_SHARP.rawValue | PG_EDGE_SEAM.rawValue)
        mesh = try mesh.setEdgeFlags(edgeIDs: [bottom], setFlags: flags, clearFlags: 0).get().mesh
        mesh = try mesh.settingCreases(edgeIDs: [bottom], weights: [0.5])
        let mark = try XCTUnwrap(mesh.findEdge(id: bottom)).flags
        let result = try mesh.cut(along: mesh.knifePath([.edge(bottom, fraction: 0.3), .face(face, [0.9, 0, -0.4]), .edge(top, fraction: 0.4)])).get()
        try check(mesh, result, "attributes")
        for f in result.mesh.faces { XCTAssertEqual(f.materialSlot, 3) }
        let decal = try XCTUnwrap(result.mesh.uvCoordinates(layerID: 1)), paint = try XCTUnwrap(result.mesh.cornerColors(layerID: 0))
        XCTAssertEqual(result.mesh.uvLayers, mesh.uvLayers)
        for (i, c) in result.mesh.corners.enumerated() {
            let p = result.mesh.position(c.vertexID), x = Float(p.x / 2), y = Float(-p.z)
            let expected = base[0] + (base[1] - base[0]) * x + (base[3] - base[0]) * y
            XCTAssertLessThan(simd_distance(SIMD2(c.uv.x, c.uv.y), expected), 1e-5)
            XCTAssertLessThan(simd_distance(decal[i], SIMD2(x / 2, y / 4)), 1e-5)
            XCTAssertLessThan(simd_distance(paint[i], SIMD4(x, y, 0.25, 1)), 1e-5)
        }
        let halves = result.mesh.edges.filter { result.mesh.position($0.v0).z == 0 && result.mesh.position($0.v1).z == 0 }
        XCTAssertEqual(halves.count, 2)
        XCTAssertTrue(halves.allSatisfy { $0.flags == mark })
        XCTAssertTrue(result.mesh.edges.filter { e in !halves.contains { $0.id == e.id } }.allSatisfy { $0.flags == 0 })
    }

    func testRefusalsChangeNothingAndNameThePlace() throws {
        let mesh = MeshHandle.cube(), face = mesh.faces[0].id, vertex = mesh.vertices[0].id
        func refusal(_ body: () throws -> Void) -> String { do { try body(); return "" } catch { return error.localizedDescription } }
        XCTAssertTrue(refusal { _ = try mesh.knifePath([.vertex(vertex)]) }.contains("two points"))
        XCTAssertTrue(refusal { _ = try mesh.knifePath([.vertex(vertex), .vertex(999_999)]) }.contains("point 2"))
        XCTAssertTrue(refusal { _ = try mesh.traceCut(from: .vertex(vertex), to: .vertex(vertex), eye: .direction([0, -1, 0])) }.contains("line up"))
        let off = KnifeSegment(from: .face(face, [40, 40, 40]), to: .vertex(vertex), faceID: face, start: .zero, end: .zero)
        XCTAssertTrue(refusal { _ = try mesh.cut(along: [off]).get() }.contains("face \(face)"))
        // Tracing refuses the same point, and does not leave it to the cut.
        XCTAssertTrue(refusal { _ = try mesh.traceCut(from: .face(face, [40, 40, 40]), to: .vertex(vertex), eye: .direction([0.3, -1, 0.2])) }.contains("not on face \(face)"))
        XCTAssertTrue(refusal { _ = try mesh.cut(along: []).get() }.contains("two points"))
        let bad = KnifeSegment(from: .edge(mesh.edges[0].id, fraction: .nan), to: .vertex(vertex), faceID: face, start: .zero, end: .zero)
        XCTAssertTrue(refusal { _ = try mesh.cut(along: [bad]).get() }.contains("fraction"))
        XCTAssertTrue(refusal { _ = try mesh.traceCut(from: .vertex(vertex), to: .face(face, [.infinity, 0, 0]), eye: .direction([0, -1, 0])) }.contains("finite"))
    }

    /// Random paths over many shapes and views. Each cut must be valid, and nearly all must succeed.
    func testSeededRandomPaths() throws {
        var random = SeededRandom(20_261_223)
        var shapes: [(name: String, mesh: MeshHandle, flat: Bool)] = [
            ("cube", .cube(), true), ("grid", try grid(6), true), ("hills", try grid(6) { 0.15 * sin(3 * $0) * cos(2 * $1) }, false),
            ("star", try sheet((0..<14).map { let a = Double($0) * .pi / 7, r = $0 % 2 == 0 ? 1.0 : 0.45; return [r * cos(a), r * sin(a)] }), true),
            ("n-gon", try sheet((0..<9).map { let a = Double($0) * 2 * .pi / 9; return [cos(a), sin(a)] }), true)
        ]
        shapes += try BevelBaselineTests.sources().filter { ["sphere", "difference", "union", "cylinder"].contains($0.0) }
            .map { ($0.0, $0.1, $0.0 != "sphere") }
        var tried = 0, made = 0, branches = 0, refusals: [String: Int] = [:], unseen: [String: Int] = [:]
        for (name, mesh, flat) in shapes {
            let bounds = mesh.bounds, centre = (bounds.min + bounds.max) / 2, size = simd_length(bounds.max - bounds.min)
            for round in 0..<60 {
                // A random eye, above the shape for sheets, and clicks through a real view.
                var out = SIMD3(random.unit() - 0.5, random.unit() * 0.5 + 0.25, random.unit() - 0.5)
                if !["cube", "sphere", "difference", "union", "cylinder"].contains(name) { out.y = 1 }
                out = simd_normalize(out)
                let perspective = round % 2 == 0, through = round % 5 == 4
                let eye: KnifeEye = perspective ? .position(centre + out * size * 1.6) : .direction(-out)
                func pick() -> KnifePoint? {
                    let spot = centre + SIMD3(random.unit() - 0.5, random.unit() - 0.5, random.unit() - 0.5) * size * 0.6
                    let origin = perspective ? centre + out * size * 1.6 : spot + out * size * 2
                    guard let hit = mesh.raycast(origin: origin, direction: simd_normalize(spot - origin)) else { return nil }
                    switch Int(random.unit() * 4) {
                    case 0: return .vertex(hit.nearestVertexID)
                    case 1: return .edge(hit.nearestEdgeID, fraction: random.unit() < 0.5 ? 0.5 : 0.1 + 0.8 * random.unit())
                    default: return .face(hit.faceID, hit.point)
                    }
                }
                let points = (0..<(2 + Int(random.unit() * 4))).compactMap { _ in pick() }
                guard points.count >= 2, zip(points, points.dropFirst()).allSatisfy({ $0 != $1 }) else { continue }
                let label = "\(name) round \(round)"
                let closed = points.count >= 3 && round % 3 == 0 && points.first != points.last
                var segments: [KnifeSegment] = []
                do {
                    for i in 0..<(closed ? points.count : points.count - 1) {
                        segments += try mesh.traceCut(from: points[i], to: points[(i + 1) % points.count], eye: eye, through: through)
                    }
                } catch { unseen["\(name): \(error.localizedDescription)", default: 0] += 1; continue }
                // Branch from part way along a cut to a corner of the same face. The star is not convex, so a branch could leave it.
                if name != "star", round % 4 != 1, let start = segments.filter({ $0.faceID != nil }).randomElement(using: &random), let id = start.faceID,
                   let face = mesh.findFace(id: id), let corner = mesh.loop(face).randomElement(using: &random) {
                    let place = simd_mix(start.start, start.end, SIMD3(repeating: 0.2 + 0.6 * random.unit()))
                    let branch = KnifeSegment(from: .face(id, place), to: .vertex(corner.vertexID), faceID: id, start: place, end: mesh.position(corner.vertexID))
                    segments.insert(branch, at: random.unit() < 0.5 ? 0 : segments.count)
                    branches += 1
                }
                tried += 1
                switch mesh.cut(along: segments) {
                case .success(let result):
                    made += 1
                    try check(mesh, result, flat: flat, label)
                    if flat { XCTAssertEqual(result.mesh.signedVolume, mesh.signedVolume, accuracy: 1e-8, label) }
                    try checkMaps(mesh, result.mesh, label)
                case .failure(let error): refusals["\(name): \(error.localizedDescription)", default: 0] += 1
                }
            }
        }
        print("cuts made \(made) of \(tried), \(branches) with a branch", refusals.map { "\($0.value) x \($0.key)" }.sorted().joined(separator: "\n"))
        print("not traced", unseen.map { "\($0.value) x \($0.key)" }.sorted().joined(separator: "\n"))
        // Only lines of sight that line up may stop a trace between visible points.
        XCTAssertLessThan(Double(unseen.values.reduce(0, +)), 0.05 * Double(tried))
        XCTAssertGreaterThan(tried, 400)
        XCTAssertGreaterThan(branches, 200)
        XCTAssertGreaterThanOrEqual(Double(made), 0.97 * Double(tried))
    }

    /// New corners lie within the UV range of the old face, and old corners keep theirs.
    private func checkMaps(_ before: MeshHandle, _ after: MeshHandle, _ label: String) throws {
        let old = Dictionary(uniqueKeysWithValues: before.corners.map { ($0.id, $0.uv) })
        let low = before.corners.reduce(SIMD2<Float>(repeating: .infinity)) { simd_min($0, SIMD2($1.uv.x, $1.uv.y)) }
        let high = before.corners.reduce(SIMD2<Float>(repeating: -.infinity)) { simd_max($0, SIMD2($1.uv.x, $1.uv.y)) }
        for c in after.corners {
            if let uv = old[c.id] { XCTAssertTrue(uv.x == c.uv.x && uv.y == c.uv.y, label) }
            XCTAssertTrue(c.uv.x >= low.x - 1e-5 && c.uv.y >= low.y - 1e-5 && c.uv.x <= high.x + 1e-5 && c.uv.y <= high.y + 1e-5, label)
        }
    }
}
