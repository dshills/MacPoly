import CryptoKit
@testable import PolyCore
import XCTest
import simd

/// Stamps that are placed again, long segments, and dabs on the plane of symmetry.
final class SculptStrokeFixTests: XCTestCase {
    private typealias V = SIMD3<Double>
    private static let id = MeshID(rawValue: UUID(uuidString: "6B1D1C52-1F6B-4D53-9C0E-2F0B7B6B7A01")!)

    private func positions(_ mesh: MeshHandle) -> [V] { mesh.vertices.map { V(pgVec3d: $0.position) } }
    private func plate(_ n: Int = 60) throws -> MeshHandle {
        try MeshHandle.plane(width: 2, depth: 2, segX: UInt32(n), segZ: UInt32(n)).commitTriangulate().get().mesh
    }

    /// A ball whose faces are mirrored across X as well as its points.
    private func mirroredBall() throws -> MeshHandle {
        let mesh = try MeshHandle.uvSphere(radius: 1, segments: 48, rings: 32).commitTriangulate().get().mesh
        let all = positions(mesh), index = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        var points: [V] = [], place: [V: UInt32] = [:], corners: [UInt32] = []
        func point(_ p: V) -> UInt32 {
            let key = V(abs(p.x) < 1e-9 ? 0 : p.x, p.y, p.z)
            if let i = place[key] { return i }
            points.append(key)
            place[key] = UInt32(points.count - 1)
            return UInt32(points.count - 1)
        }
        for face in mesh.faces {
            let p = (0..<3).map { all[index[mesh.corners[Int(face.cornerStart) + $0].vertexID]!] }
            guard p.allSatisfy({ $0.x > -1e-9 }) else { continue }
            corners += p.map(point)
            corners += p.reversed().map { point(V(-$0.x, $0.y, $0.z)) }
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: .init(repeating: 3, count: corners.count / 3), faceVertexIndices: corners).get().mesh
    }

    /// The index of each point's partner on the other side of X.
    private func partners(_ mesh: MeshHandle) throws -> [Int] {
        func key(_ p: V) -> SIMD3<Int> { let q = (p + V(0.1234567, 0.2345678, 0.3456789)) * 1e5; return SIMD3(Int(q.x.rounded()), Int(q.y.rounded()), Int(q.z.rounded())) }
        let all = positions(mesh), place = Dictionary(uniqueKeysWithValues: all.enumerated().map { (key($1), $0) })
        return try all.map { try XCTUnwrap(place[key(V(-$0.x, $0.y, $0.z))], "The mesh is not symmetric at \($0)") }
    }

    private func check(_ before: MeshHandle, _ after: MeshHandle, _ partner: [Int], _ note: String, line: UInt = #line) {
        let a = positions(before), b = positions(after), mask = after.vertices.map(\.mask), old = before.vertices.map(\.mask)
        var worst = 0.0, moved = 0, left = 0
        for i in b.indices {
            let j = partner[i]
            worst = max(worst, simd_distance(b[i], V(-b[j].x, b[j].y, b[j].z)), Double(abs(mask[i] - mask[j])))
            if abs(a[i].x) < 1e-9, abs(b[i].x) > 1e-12 { XCTFail("\(note): a point left the plane, \(b[i])", line: line) }
            if simd_distance(a[i], b[i]) > 1e-9 || mask[i] != old[i] { moved += 1; if a[i].x < -1e-6 { left += 1 } }
        }
        XCTAssertLessThan(worst, 1e-7, note, line: line)
        XCTAssertGreaterThan(left, 0, "\(note): nothing moved on the left", line: line)
        XCTAssertGreaterThan(moved, left, "\(note): nothing moved on the right", line: line)
    }

    private enum Kind: CaseIterable { case triangles, levels }

    private func outcome(_ kind: Kind, _ mesh: MeshHandle, _ sculpt: MultiresSculpt, _ cage: MeshHandle, _ brush: MultiresBrush, _ samples: [SculptSample],
                         view: V? = nil) throws -> MeshHandle {
        let stroke = try SculptStroke(kind == .triangles ? .mesh(mesh) : .levels(sculpt, cage: cage), brush: brush)
        for s in samples { try stroke.dab(s, view: view ?? -simd_normalize(s.normal)) }
        return try stroke.finish().mesh
    }

    // MARK: 1. Placing a mask stamp again

    func testAMaskStampMovesInsteadOfPilingUp() throws {
        let cage = MeshHandle.cube(size: V(2, 2, 2)), sculpt = try MultiresSculpt(cage: cage, levels: 4)
        let brush = MultiresBrush(kind: .mask, radius: 0.1, strength: 0.4, options: .init(stamp: .init(pattern: .scales, placement: .drag)))
        let surfaces: [(String, SculptStroke.Surface, V)] = [
            ("triangles", .mesh(try plate()), V(0.1, 0, 0)), ("dynamic", .dynamic(try plate(), edgeLength: 0.05), V(0.1, 0, 0)),
            ("levels", .levels(sculpt, cage: cage), V(0.1, positions(sculpt.activeMesh).map(\.y).max()!, 0))
        ]
        for (name, surface, center) in surfaces {
            let sample = SculptSample(position: center, normal: V(0, 1, 0))
            func masks(_ sizes: [Double]) throws -> [Float] {
                let stroke = try SculptStroke(surface, brush: brush)
                for size in sizes { try stroke.place(sample, radius: size, up: V(1, 0, 0), view: V(0, -1, 0)) }
                // The vertex view borrows storage from the finished mesh.
                let mesh = try stroke.finish().mesh
                return withExtendedLifetime(mesh) { mesh.vertices.map(\.mask) }
            }
            let once = try masks([0.4])
            XCTAssertGreaterThan(once.max()!, 0, name)
            XCTAssertEqual(try masks([0.6, 0.2, 0.5, 0.4]), once, name)
        }
    }

    // MARK: 2. Long segments

    func testALongSegmentIsFinished() throws {
        let mesh = try plate()
        for kind in [SculptBrushKind.layer, .draw, .mask, .nudge] {
            let stroke = try SculptStroke(.mesh(mesh), brush: MultiresBrush(kind: kind, radius: 0.005, strength: 1, options: .init()))
            try stroke.run([V(-0.5, 0, 0), V(0.5, 0, 0)].map { SculptSample(position: $0, normal: V(0, 1, 0)) }, view: V(0, -1, 0))
            let result = try stroke.finish().mesh, start = positions(mesh)
            let touched = result.vertices.indices.filter { simd_distance(V(pgVec3d: result.vertices[$0].position), start[$0]) > 1e-9 || result.vertices[$0].mask > 0 }
            XCTAssertGreaterThan(touched.map { start[$0].x }.max() ?? -1, 0.46, kind.rawValue)
        }
    }

    func testAnEndlessStrokeIsRefused() throws {
        let stroke = try SculptStroke(.mesh(try plate(8)), brush: MultiresBrush(kind: .layer, radius: 1e-6, strength: 1))
        let before = try stroke.snapshot().contentHashHex
        XCTAssertThrowsError(try stroke.run([V(-0.5, 0, 0), V(0.5, 0, 0)].map { SculptSample(position: $0, normal: V(0, 1, 0)) }, view: nil)) {
            XCTAssertTrue($0.localizedDescription.contains("larger brush"), $0.localizedDescription)
        }
        XCTAssertEqual(try stroke.snapshot().contentHashHex, before)
    }

    func testAStrokeFarFromTheOriginEnds() throws {
        // Steps of 1e-3 vanish next to coordinates of 1e15.
        let stroke = try SculptStroke(.mesh(try plate(8)), brush: MultiresBrush(kind: .draw, radius: 0.004, strength: 1))
        try stroke.run([V(1e15, 0, 0), V(1e15 + 4, 0, 0)].map { SculptSample(position: $0, normal: V(0, 1, 0)) }, view: nil)
    }

    func testALongSegmentCanBeCancelled() async throws {
        let mesh = try plate()
        try await Task.detached {
            let stroke = try SculptStroke(.mesh(mesh), brush: MultiresBrush(kind: .layer, radius: 4e-5, strength: 1))
            let samples = [V(-0.5, 0, 0), V(0.5, 0, 0)].map { SculptSample(position: $0, normal: V(0, 1, 0)) }
            // A fast machine can finish the entire stroke before a timer fires.
            // Cancel inside the segment, after it has actually done some work.
            var cancelledAt: ContinuousClock.Instant?
            do {
                try stroke.run(samples, view: nil) {
                    guard cancelledAt == nil else { return XCTFail("Another batch ran after cancellation") }
                    cancelledAt = .now
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                XCTFail("The stroke ran to its end")
            } catch is CancellationError {
                let clock = try XCTUnwrap(cancelledAt)
                XCTAssertLessThan(clock.duration(to: .now), .seconds(1))
            }
        }.value
    }

    // MARK: 3. Dabs on the plane of symmetry

    func testEveryBrushIsSymmetricOnThePlane() throws {
        let mesh = try mirroredBall(), cage = MeshHandle.cube(size: V(2, 2, 2)), sculpt = try MultiresSculpt(cage: cage, levels: 4)
        for surface in Kind.allCases {
            let source = surface == .triangles ? mesh : sculpt.activeMesh, partner = try partners(source)
            let z = positions(source).filter { abs($0.x) < 1e-6 && abs($0.y - 0.2) < 0.15 }.map(\.z).max()!
            let middle = V(0, 0.2, z)
            func sample(_ p: V, _ n: V, _ d: V = .zero) -> SculptSample { SculptSample(position: p, normal: n, delta: d) }
            for kind in SculptBrushKind.allCases where kind != .faceSet {
                let brush = MultiresBrush(kind: kind, radius: kind == .pose ? 0.7 : 0.3, strength: 0.6, symmetryX: true)
                for side in [1.0, -1.0] {
                    let arrive = [sample(middle, V(0.2 * side, 0.1, 1), V(-0.1 * side, 0.03, 0.02))]
                    check(source, try outcome(surface, mesh, sculpt, cage, brush, arrive), partner, "\(surface) \(kind.rawValue) arriving from \(side)")
                    // Off the plane these keep their earlier results, which are only close to symmetric.
                    if [.clayStrips, .flatten, .scrape, .clothFold].contains(kind) { continue }
                    let step = V(0.08 * side, 0.03, 0.02)
                    let leave = [sample(middle, V(0, 0.1, 1)), sample(middle + step, V(0, 0.1, 1), step), sample(middle + step / 2, V(0, 0.1, 1), -step / 2)]
                    check(source, try outcome(surface, mesh, sculpt, cage, brush, leave), partner, "\(surface) \(kind.rawValue) leaving to \(side)")
                }
                let along = [sample(middle, V(0, 0.1, 1)), sample(middle + V(0, 0.07, 0.01), V(0, 0.1, 1), V(0, 0.07, 0.01))]
                check(source, try outcome(surface, mesh, sculpt, cage, brush, along), partner, "\(surface) \(kind.rawValue) along the plane")
            }
        }
    }

    func testBothHalvesKeepTheirOwnFaceSetOnThePlane() throws {
        let cage = MeshHandle.cube(size: V(2, 2, 2)), plain = try MultiresSculpt(cage: cage, levels: 4), ball = try mirroredBall()
        func sets(_ mesh: MeshHandle) -> [UInt32] {
            let place = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position.x) })
            return mesh.faces.map { f in (0..<Int(f.cornerCount)).reduce(0.0) { $0 + place[mesh.corners[Int(f.cornerStart) + $1].vertexID]! } < 0 ? 1 << 8 : 2 << 8 }
        }
        let mesh = try ball.settingFaceSetValues(sets(ball)), sculpt = try plain.settingFaceSetValues(sets(plain.activeMesh))
        for surface in Kind.allCases {
            let source = surface == .triangles ? mesh : sculpt.activeMesh, partner = try partners(source)
            let z = positions(source).filter { abs($0.x) < 1e-6 && abs($0.y - 0.2) < 0.15 }.map(\.z).max()!
            let middle = V(0, 0.2, z), n = V(0, 0.1, 1)
            for kind in [SculptBrushKind.draw, .smooth, .mask, .layer, .nudge, .slideRelax, .elasticGrab, .grab] {
                let brush = MultiresBrush(kind: kind, radius: 0.3, strength: 0.6, symmetryX: true, options: .init(autoMask: .faceSet))
                for side in [1.0, -1.0] {
                    let step = V(0.06 * side, 0.02, 0)
                    let first = SculptSample(position: middle + step, normal: n), last = SculptSample(position: middle, normal: n, delta: -step)
                    let along = SculptSample(position: middle + V(0, 0.05, 0), normal: n, delta: V(0, 0.05, 0))
                    let started = try outcome(surface, mesh, sculpt, cage, brush, [first])
                    let arrived = try outcome(surface, mesh, sculpt, cage, brush, [first, last])
                    check(started, arrived, partner, "\(surface) \(kind.rawValue) arriving from \(side)")
                    check(arrived, try outcome(surface, mesh, sculpt, cage, brush, [first, last, along]), partner, "\(surface) \(kind.rawValue) going on from \(side)")
                    let begun = SculptSample(position: middle, normal: n), away = SculptSample(position: middle + step, normal: n, delta: step)
                    if kind == .draw || kind == .mask { check(source, try outcome(surface, mesh, sculpt, cage, brush, [begun]), partner, "\(surface) \(kind.rawValue) in the middle") }
                    let before = try outcome(surface, mesh, sculpt, cage, brush, [begun])
                    check(before, try outcome(surface, mesh, sculpt, cage, brush, [begun, away]), partner, "\(surface) \(kind.rawValue) leaving to \(side)")
                }
            }
        }
    }

    func testPoseAndFaceSetsAreSymmetricOnThePlane() throws {
        let ball = try mirroredBall(), partner = try partners(ball), place = Dictionary(uniqueKeysWithValues: ball.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
        let centers = ball.faces.map { f in (0..<3).reduce(V.zero) { $0 + place[ball.corners[Int(f.cornerStart) + $1].vertexID]! } / 3 }
        let capped = try ball.settingFaceSetValues(centers.map { $0.y < 0.5 ? 0 : $0.x < 0 ? 1 << 8 : 2 << 8 })
        let pose = MultiresBrush(kind: .pose, radius: 0.4, strength: 1, symmetryX: true, options: .init(autoMask: .faceSet))
        let top = V(0, 0.98, 0.1), push = V(0, -0.05, 0.3)
        let stroke = try SculptStroke(.mesh(capped), brush: pose)
        try stroke.dab(SculptSample(position: top, normal: V(0, 1, 0)), view: V(0, -1, 0))
        try stroke.dab(SculptSample(position: top + push, normal: V(0, 1, 0), delta: push), view: V(0, -1, 0))
        check(capped, try stroke.finish().mesh, partner, "pose")

        // A brush smaller than the faces still paints both sides.
        let index = Dictionary(uniqueKeysWithValues: centers.enumerated().map { (SIMD3<Int>(Int(($1.x * 1e5).rounded()), Int((($1.y + 0.12345) * 1e5).rounded()), Int((($1.z + 0.12345) * 1e5).rounded())), $0) })
        for radius in [0.01, 0.3] {
            let paint = try SculptStroke(.mesh(ball), brush: MultiresBrush(kind: .faceSet, radius: radius, strength: 1, symmetryX: true, frontFaceOnly: true), faceSet: 3)
            try paint.dab(SculptSample(position: V(0, 0.31, 0.95), normal: V(0, 0.3, 1)), view: V(0.8, 0, -0.6))
            let values = try paint.finish().mesh.faceSetValues
            XCTAssertTrue(values.contains(3 << 8))
            for (key, i) in index { XCTAssertEqual(values[i], values[try XCTUnwrap(index[SIMD3(-key.x, key.y, key.z)])], "\(radius)") }
        }
    }

    // MARK: Everything else stays as it was

    func testOtherStrokesKeepTheirResult() throws {
        let ball = try MeshHandle.uvSphere(id: Self.id, radius: 1, segments: 40, rings: 24).commitTriangulate().get().mesh
        XCTAssertEqual(ball.contentHashHex, "0d8476a015b6dcd58c0be5dec0582412d69ab26c9a5cd661354f30bfd8428e31",
                       "The starting sphere changed before any brush ran")
        let mesh = try ball.rebuildingWithPositions(positions(ball).map { $0 * (1 + 0.04 * sin(9 * $0.y) * cos(7 * $0.z)) }).get()
        let cage = MeshHandle.cube(id: Self.id, size: V(2, 2, 2)), sculpt = try MultiresSculpt(cage: cage, levels: 4)
        let sided = (0..<5).map { i in simd_normalize(V(0.2 + 0.06 * Double(i), 0.3 + 0.05 * Double(i), 0.9)) }
        let crossing = (0..<5).map { i in simd_normalize(V(-0.13 + 0.07 * Double(i), 0.3 + 0.05 * Double(i), 0.9)) }
        let middle = (0..<5).map { i in simd_normalize(V(0, 0.2 + 0.05 * Double(i), 0.9)) }
        var found: [String: String] = [:]
        for kind in SculptBrushKind.allCases {
            var hash = SHA256()
            for (name, path, symmetric) in [("sided", sided, true), ("crossing", crossing, true), ("free", crossing, false), ("middle", middle, true)] {
                // On the plane these used to differ from side to side.
                if name == "middle", [.twist, .clothFold, .pose, .faceSet].contains(kind) { continue }
                for optional in [false, true] {
                    var brush = MultiresBrush(kind: kind, radius: kind == .pose ? 0.7 : 0.3, strength: 0.5, symmetryX: symmetric)
                    if optional {
                        brush.options = .init(autoMask: [.connected, .cavities], stamp: kind.takesStamp ? .init(pattern: .scales, placement: .along) : nil)
                        if !kind.takesAutoMask { brush.options = nil }
                    }
                    for surface in [SculptStroke.Surface.mesh(mesh), .dynamic(mesh, edgeLength: 0.09), .levels(sculpt, cage: cage)] {
                        let stroke = try SculptStroke(surface, brush: brush)
                        try stroke.run(path.map { SculptSample(position: $0, normal: $0, pressure: 0.9) }, view: nil)
                        let result = try stroke.finish().mesh
                        hash.update(data: Data(result.contentHashHex.utf8))
                        if kind == .faceSet { hash.update(data: Data(result.faceSetValues.map { UInt8(truncatingIfNeeded: $0 >> 8) })) }
                    }
                }
            }
            found[kind.rawValue] = hash.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
        }
        XCTAssertEqual(found, Self.recorded, found.sorted { $0.key < $1.key }.map { "\"\($0.key)\": \"\($0.value)\"" }.joined(separator: ", "))
    }

    /// Recorded with the libraries of commit 0ea02c24, before these fixes.
    private static let recorded: [String: String] = [
        "blob": "7b5749170457779b", "clayStrips": "e886d1c90fdceeda", "clothFold": "7b9ba35f411b4d3e", "crease": "9f25da8b2ca25ac7",
        "draw": "9cf8600c84d8466c", "elasticGrab": "192b2921739e57df", "faceSet": "7bee7b8406472af1", "fill": "abfb65d226b76e2f",
        "flatten": "c84e9753892d3c61", "grab": "3dc5363f4e6224bf", "inflate": "5ca2533471c2a369", "layer": "774b83b10d703a44",
        "mask": "1cc4fbaf6dbbe19d", "multiplaneScrape": "da848b1d18929a64", "nudge": "8e8930f7e7f6f368", "pinch": "2a5e7c0e81d4c2a1",
        "pose": "5ce8b011ce668312", "scrape": "31afaf0c3eae3e76", "slideRelax": "7fe3169e381c9605", "smooth": "8dfa843ce1848a23",
        "snakeHook": "68f1f92eb66fa7eb", "twist": "d5deeb49727d1746"
    ]

    // MARK: Only the side facing the viewer

    func testFacingSideIsMirroredWithTheStroke() throws {
        let mesh = try mirroredBall(), partner = try partners(mesh)
        // Looking along X, the half under the pointer faces the viewer and the other half faces away.
        for side in [1.0, -1.0] {
            let a = simd_normalize(V(0.6 * side, 0.3, 0.7)), b = simd_normalize(V(0.68 * side, 0.45, 0.7))
            for kind in SculptBrushKind.allCases where kind != .clothFold && kind != .faceSet {
                let brush = MultiresBrush(kind: kind, radius: kind == .pose ? 0.7 : 0.3, strength: 0.6, symmetryX: true, frontFaceOnly: true)
                let stroke = try SculptStroke(.mesh(mesh), brush: brush)
                try stroke.run([.init(position: a, normal: a, pressure: 1), .init(position: b, normal: b, pressure: 1)], view: V(-side, 0, 0))
                check(mesh, try stroke.finish().mesh, partner, "\(kind.rawValue) from \(side)")
            }
        }
        // The side that faces away stays as it is, on both halves.
        let edge = simd_normalize(V(0.3, 0, 1)), view = V(-1, 0, 0.26)
        XCTAssertLessThan(simd_dot(edge, view), 0, "The pointer is on the facing side")
        let stroke = try SculptStroke(.mesh(mesh), brush: MultiresBrush(kind: .draw, radius: 0.5, strength: 0.6, symmetryX: true, frontFaceOnly: true))
        try stroke.dab(.init(position: edge, normal: edge, pressure: 1), view: simd_normalize(view))
        let result = try stroke.finish().mesh
        check(mesh, result, partner, "edge")
        let before = positions(mesh), after = positions(result)
        let away = before.indices.filter { simd_distance(before[$0], V(edge.x * (before[$0].x < 0 ? -1 : 1), edge.y, edge.z)) < 0.4 &&
            simd_dot(simd_normalize(V(abs(before[$0].x), before[$0].y, before[$0].z)), simd_normalize(view)) > 0.1 }
        XCTAssertGreaterThan(away.filter { before[$0].x < 0 }.count, 0)
        XCTAssertTrue(away.allSatisfy { before[$0] == after[$0] })
    }

    func testMultiresRefitFollowsMirroredDabsAcrossTheSurface() throws {
        let cage = MeshHandle.cube(), original = try MultiresSculpt(cage: cage, levels: 4)
        let session = try MultiresSession(sculpt: original, cage: cage)
        let brush = MultiresBrush(kind: .draw, radius: 0.19, strength: 0.08, symmetryX: true)
        var rebuilt = original
        for i in 0..<12 {
            let n = simd_normalize(V(0.55 * sin(Double(i)), 0.4 * cos(Double(i)), 1))
            let sample = SculptSample(position: n * 0.84, normal: n)
            try session.dab(brush: brush, sample: sample)
            // Reopening the level builds a fresh spatial index for every dab.
            rebuilt = try rebuilt.applying(brush, samples: [sample], cage: cage)
        }
        let result = try session.finish()
        XCTAssertNotEqual(result, original)
        let error = zip(positions(result.activeMesh), positions(rebuilt.activeMesh)).map { simd_distance($0, $1) }
        XCTAssertLessThan(try XCTUnwrap(error.max()), 1e-8)
    }

}
