import PolyCore
import XCTest
import simd

/// Two visible parts of a level that touch in a single point.
final class SculptTouchingPartsTests: XCTestCase {
    private typealias V = SIMD3<Double>
    private let cage = MeshHandle.cube(size: V(2, 2, 2))

    private func ids(_ mesh: MeshHandle, _ face: Int) -> Set<UInt64> {
        let f = mesh.faces[face]
        return Set((f.cornerStart..<(f.cornerStart + f.cornerCount)).map { mesh.corners[Int($0)].vertexID })
    }
    /// Set 1 and set 2 are one face each and share one corner. The rest is set 3.
    private func marked() throws -> (sculpt: MultiresSculpt, faces: [Int]) {
        let sculpt = try MultiresSculpt(cage: cage, levels: 3).switching(to: 2, cage: cage), mesh = sculpt.activeMesh
        let other = try XCTUnwrap(mesh.faces.indices.first { ids(mesh, 0).intersection(ids(mesh, $0)).count == 1 })
        return (try sculpt.settingFaceSetValues(mesh.faces.indices.map { $0 == 0 ? 1 << 8 : $0 == other ? 2 << 8 : 3 << 8 }), [0, other])
    }
    private func check(_ sculpt: MultiresSculpt, _ count: Int = 2, line: UInt = #line) {
        XCTAssertEqual(sculpt.visibleMesh.faceCount, count, line: line)
        XCTAssertFalse(sculpt.visibleMesh.faceSetValues.contains(3 << 8), line: line)
    }

    func testHidingPaintingAndReopening() throws {
        let (sculpt, faces) = try marked()
        guard case .setMultires(_, let result?) = try SculptSurface(meshID: cage.meshID, base: cage, sculpt: sculpt).editing(.hide(3)) else { return XCTFail() }
        check(result)
        XCTAssertEqual(result.activeMesh.faceCount, 96)
        // Finer, each part has points of its own that a brush can move.
        let fine = try result.switching(to: 3, cage: cage)
        check(fine, 8)

        let index = Dictionary(uniqueKeysWithValues: result.activeMesh.vertices.map { ($0.id, V(pgVec3d: $0.position)) })
        let p = ids(result.activeMesh, faces[0]).reduce(V.zero) { $0 + index[$1]! } / 4
        for kind in [SculptBrushKind.draw, .mask, .faceSet] {
            let stroke = try SculptStroke(.levels(fine, cage: cage), brush: MultiresBrush(kind: kind, radius: 0.6, strength: 0.5))
            try stroke.run([SculptSample(position: p, normal: simd_normalize(p))], view: nil)
            XCTAssertEqual(try stroke.snapshot().faceCount, 8)
            guard case .levels(let painted) = try stroke.finish() else { return XCTFail() }
            XCTAssertNotEqual(painted.activeMesh.contentHashHex, fine.activeMesh.contentHashHex)
            check(painted, 8)
            let record = try JSONDecoder().decode(MultiresSculpt.Record.self, from: JSONEncoder().encode(painted.record))
            let opened = try MultiresSculpt(cage: cage, record: record)
            XCTAssertEqual(opened.visibleMesh.contentHashHex, painted.visibleMesh.contentHashHex)
        }
    }

    /// A record in this state must open, however it was made.
    func testOpeningARecord() throws {
        var record = try marked().sculpt.record
        for i in record.levels[1].faceSets.indices where record.levels[1].faceSets[i].number == 3 { record.levels[1].faceSets[i].hidden = true }
        check(try MultiresSculpt(cage: cage, record: record))
        // Nothing to look at is refused with a reason.
        for i in record.levels[1].faceSets.indices { record.levels[1].faceSets[i].hidden = true }
        XCTAssertThrowsError(try MultiresSculpt(cage: cage, record: record)) { XCTAssertTrue($0.localizedDescription.contains("Keep some faces visible")) }
    }

    /// A flat square of 8 by 8 faces. Four blocks of 2 by 2 show. They touch in one point on each side of X.
    func testAMirroredStrokeOverASplitPoint() throws {
        let square = MeshHandle.plane(width: 2, depth: 2, segX: 1, segZ: 1), sculpt = try MultiresSculpt(cage: square, levels: 3)
        let mesh = sculpt.activeMesh, start = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0) })
        let blocks = mesh.faces.map { f -> SIMD2<Int> in
            let c = (0..<4).reduce(V.zero) { $0 + V(pgVec3d: start[mesh.corners[Int(f.cornerStart) + $1].vertexID]!.position) } / 4
            return SIMD2(Int((c.x + 1) / 0.5), Int((c.z + 1) / 0.5))
        }
        let shown: Set<SIMD2<Int>> = [SIMD2(0, 1), SIMD2(1, 2), SIMD2(2, 2), SIMD2(3, 1)]
        let hidden = try sculpt.settingFaceSetValues(blocks.map { shown.contains($0) ? 0 : 1 << 8 | 1 << 24 }), view = hidden.visibleMesh
        XCTAssertEqual(view.faceCount, 16)
        let used = Set(view.faces.flatMap { f in (0..<4).map { mesh.corners[Int(mesh.faces[place(mesh, f.id)].cornerStart) + $0].vertexID } })
        let split = view.vertices.filter { start[$0.id] == nil }
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(view.vertexCount, used.count + 2)
        XCTAssertEqual(Set(split.map { V(pgVec3d: $0.position).x }), [-0.5, 0.5])
        // Picking there finds a face of the level.
        let pinch = V(-0.5, 0, 0), hit = try XCTUnwrap(view.makeSurfaceIndex().get().nearest(to: pinch))
        XCTAssertTrue(mesh.faces.contains { $0.id == hit.faceID })

        let locked = Set(mesh.faces.indices.filter { !shown.contains(blocks[$0]) }.flatMap { ids(mesh, $0) })
        for kind in [SculptBrushKind.draw, .mask, .smooth, .grab, .faceSet] {
            var source = hidden
            if kind == .smooth { source = try hidden.applying(MultiresBrush(kind: .draw, radius: 0.6, strength: 0.5), samples: [SculptSample(position: V(-0.75, 0, -0.25), normal: V(0, 1, 0))], cage: square) }
            let before = Dictionary(uniqueKeysWithValues: source.activeMesh.vertices.map { ($0.id, $0) })
            let stroke = try SculptStroke(.levels(source, cage: square), brush: MultiresBrush(kind: kind, radius: 0.6, strength: 0.5, symmetryX: true))
            var last: MeshHandle?
            for step in 0..<4 {
                let up = kind == .grab ? 0.05 * Double(step) : 0
                try stroke.dab(SculptSample(position: pinch + V(0, up, 0), normal: V(0, 1, 0), delta: V(0, step > 0 && kind == .grab ? 0.05 : 0, 0)), view: V(0, -1, 0))
                last = try stroke.snapshot()
            }
            guard case .levels(let result) = try stroke.finish() else { return XCTFail() }
            // The preview that followed the stroke is what a new build of the view gives.
            XCTAssertEqual(last?.contentHashHex, result.visibleMesh.contentHashHex, kind.rawValue)
            let after = Dictionary(uniqueKeysWithValues: result.activeMesh.vertices.map { ($0.id, $0) })
            for id in locked {
                XCTAssertEqual(V(pgVec3d: after[id]!.position), V(pgVec3d: before[id]!.position), kind.rawValue)
                XCTAssertEqual(after[id]!.mask, before[id]!.mask, kind.rawValue)
            }
            // Every corner of the view, split or not, is where the level has it.
            for f in result.visibleMesh.faces {
                let own = result.activeMesh.faces[place(result.activeMesh, f.id)]
                XCTAssertEqual(f.flags, own.flags)
                for k in 0..<4 {
                    let a = result.visibleMesh.vertices.first { $0.id == result.visibleMesh.corners[Int(f.cornerStart) + k].vertexID }!
                    let b = after[result.activeMesh.corners[Int(own.cornerStart) + k].vertexID]!
                    XCTAssertEqual(V(pgVec3d: a.position), V(pgVec3d: b.position))
                    XCTAssertEqual(a.mask, b.mask)
                }
            }
            if kind == .faceSet {
                let set = stroke.faceSet << 8
                for (i, value) in result.faceSetValues.enumerated() where !shown.contains(blocks[i]) { XCTAssertEqual(value, hidden.faceSetValues[i]) }
                let painted = Set(result.faceSetValues.indices.filter { result.faceSetValues[$0] == set }.map { blocks[$0] })
                XCTAssertEqual(painted, shown, "Both parts on both sides")
                continue
            }
            // Each block has free points, and the two sides match.
            let changed = result.activeMesh.vertices.filter { $0.mask != before[$0.id]!.mask || V(pgVec3d: $0.position) != V(pgVec3d: before[$0.id]!.position) }
            XCTAssertGreaterThanOrEqual(changed.count, 4, kind.rawValue)
            if kind == .smooth { continue }
            for v in changed {
                let p = V(pgVec3d: v.position)
                XCTAssertTrue(changed.contains { simd_distance(V(pgVec3d: $0.position), V(-p.x, p.y, p.z)) < 1e-9 && abs($0.mask - v.mask) < 1e-6 }, kind.rawValue)
            }
        }
    }
    private func place(_ mesh: MeshHandle, _ id: UInt64) -> Int { mesh.faces.firstIndex { $0.id == id }! }
}
