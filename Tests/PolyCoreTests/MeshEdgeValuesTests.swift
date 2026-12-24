import PolyGeometry
import XCTest
import simd
@testable import PolyCore

final class MeshEdgeValuesTests: XCTestCase {
    private func crease(_ mesh: MeshHandle, _ id: UInt64) -> Double { Double(pg_edge_crease_weight(mesh.findEdge(id: id)!.flags)) }
    private func weight(_ mesh: MeshHandle, _ id: UInt64) -> Double { Double(pg_edge_bevel_weight(mesh.findEdge(id: id)!.flags)) }

    private func openEdges(_ mesh: MeshHandle) -> Int {
        var uses: [UInt64: Int] = [:]
        for corner in mesh.corners { uses[corner.edgeID, default: 0] += 1 }
        return uses.values.filter { $0 != 2 }.count
    }

    func testCreaseAndBevelWeightDoNotDisturbEachOther() throws {
        let cube = MeshHandle.cube(), id = cube.edges[3].id, sharp = UInt32(PG_EDGE_SHARP.rawValue), full = UInt32(PG_EDGE_CREASE.rawValue)
        for bevel in [0, 0.001, 0.25, 0.5, 0.999, 1] as [Float] {
            for amount in [0, 0.001, 0.3, 0.75, 1] as [Float] {
                let marked = try cube.setEdgeFlags(edgeIDs: [id], setFlags: sharp, clearFlags: 0).get().mesh
                let one = try marked.settingCreases(edgeIDs: [id], weights: [amount]).settingBevelWeights(edgeIDs: [id], weights: [bevel])
                let two = try marked.settingBevelWeights(edgeIDs: [id], weights: [bevel]).settingCreases(edgeIDs: [id], weights: [amount])
                for mesh in [one, two] {
                    XCTAssertEqual(crease(mesh, id), Double(amount), accuracy: 2.6e-4)
                    XCTAssertEqual(weight(mesh, id), Double(bevel), accuracy: 1.3e-4)
                    XCTAssertEqual(mesh.findEdge(id: id)!.flags & 3, sharp)
                }
                let cleared = try one.setEdgeFlags(edgeIDs: [id], setFlags: 0, clearFlags: full).get().mesh
                XCTAssertEqual(crease(cleared, id), 0)
                XCTAssertEqual(weight(cleared, id), Double(bevel), accuracy: 1.3e-4)
                let removed = try one.settingBevelWeights(edgeIDs: [id], weights: [0])
                XCTAssertEqual(weight(removed, id), 0)
                XCTAssertEqual(crease(removed, id), Double(amount), accuracy: 2.6e-4)
            }
        }
        // Without a bevel weight the stored form is the one from before.
        for amount in [0.1, 0.123456, 0.9999] as [Float] {
            XCTAssertEqual(try cube.settingCreases(edgeIDs: [id], weights: [amount]).findEdge(id: id)!.flags, (amount.bitPattern + 1) << 2)
        }
    }

    func testWeightsSurviveOtherTools() throws {
        let cube = MeshHandle.cube(), id = cube.edges[0].id
        let mesh = try cube.settingBevelWeights(edgeIDs: [id], weights: [0.5])
        let e = cube.findEdge(id: id)!
        let away = cube.faces.first { face in !cube.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].contains { $0.vertexID == e.v0 || $0.vertexID == e.v1 } }
        let other = away?.id ?? cube.faces.first { face in !cube.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].contains { $0.edgeID == id } }!.id
        XCTAssertEqual(weight(try MeshTool.solidifyFaces.run(on: mesh, domain: .face, ids: [other], values: .init(["thickness": 0.1])).result.mesh, id), 0.5, accuracy: 1e-4)
        XCTAssertEqual(weight(try mesh.insetFaces(faceIDs: [other], thickness: 0.1, depth: 0).get().mesh, id), 0.5, accuracy: 1e-4)
    }

    func testWeightedBevelGivesEachEdgeItsWidth() throws {
        let cube = MeshHandle.cube(size: [2, 2, 2]), ids = cube.edges.map(\.id)
        // Equal weights give a bevel of that share of the width.
        for share in [0.25, 1] as [Float] {
            let even = try cube.settingBevelWeights(edgeIDs: ids, weights: ids.map { _ in share })
            let made = try even.applyBevel(width: 0.4, segments: 3, filter: .weight, angleDegrees: 30, shape: .init()).get().mesh
            let plain = try cube.bevel(.edge, ids: ids, width: 0.4 * Double(share), segments: 3).result.mesh
            // The corners are divided more finely, so only the shape is about the same.
            XCTAssertEqual(made.surfaceVolume, plain.surfaceVolume, accuracy: 0.02)
            XCTAssertEqual(made.bounds.max.x, plain.bounds.max.x, accuracy: 1e-9)
        }
        // One edge, straight profile: a wedge of width times weight is cut off.
        let one = try cube.settingBevelWeights(edgeIDs: [ids[0]], weights: [0.5]).applyBevel(width: 0.4, segments: 1, filter: .weight, angleDegrees: 30, shape: .init()).get().mesh
        XCTAssertEqual(one.surfaceVolume, 8 - 0.2 * 0.2 / 2 * 2, accuracy: 1e-9)
        for corner in MeshBevelCorner.allCases { for segments in [1, 2, 6] {
            var weights = ids.indices.map { Float($0 % 4 + 1) / 4 }
            weights[5] = 0
            let mixed = try cube.settingBevelWeights(edgeIDs: ids, weights: weights)
                .applyBevel(width: 0.4, segments: UInt32(segments), filter: .weight, angleDegrees: 30, shape: .init(corner: corner)).get().mesh
            XCTAssertTrue(mixed.validate().isValid)
            XCTAssertEqual(openEdges(mixed), 0, "\(corner) \(segments)")
            XCTAssertLessThan(mixed.surfaceVolume, 8)
        } }
        XCTAssertEqual(try cube.applyBevel(width: 0.4, segments: 2, filter: .weight, angleDegrees: 30, shape: .init()).get().mesh.faces.count, 6)
    }

    func testLengthsAreExactInTheScene() throws {
        let sheet = MeshHandle.plane(width: 4, depth: 4, segX: 4, segZ: 4)
        let world = Transform(translation: [3, 1, 2], scale: [2, 1, 0.5]).matrix
        let row = sheet.edges.filter { abs(sheet.findVertex(id: $0.v0)!.position.z) < 1e-9 && abs(sheet.findVertex(id: $0.v1)!.position.z) < 1e-9 }.map(\.id)
        let cube = MeshHandle.cube(), ring = Set(cube.edges.map(\.id))
        let cases: [(MeshHandle, Set<UInt64>)] = [(sheet, Set(row)), (sheet, [row[0], row[2]]), (cube, ring), (cube, Set(ring.sorted().prefix(4)))]
        for (mesh, ids) in cases {
            let made = try mesh.setting(.init(length: 1.25), edgeIDs: ids.sorted(), world: world)
            let now = try XCTUnwrap(made.edgeSummary(ids, world: world))
            XCTAssertEqual(now.lengths.lowerBound, 1.25, accuracy: 1e-5)
            XCTAssertEqual(now.lengths.upperBound, 1.25, accuracy: 1e-5)
            XCTAssertEqual(made.corners.map(\.uv.x), mesh.corners.map(\.uv.x))
            let touched = Set(mesh.edges.filter { ids.contains($0.id) }.flatMap { [$0.v0, $0.v1] })
            func center(_ m: MeshHandle) -> SIMD3<Double> { touched.reduce(.zero) { let p = m.findVertex(id: $1)!.position; return $0 + SIMD3(p.x, p.y, p.z) } / Double(touched.count) }
            XCTAssertLessThan(simd_distance(center(mesh), center(made)), 1e-9)
        }
        for bad in [0, -1, .nan, .infinity] { XCTAssertThrowsError(try sheet.setting(.init(length: bad), edgeIDs: [row[0]], world: world)) }
    }
}

private extension MeshHandle {
    var surfaceVolume: Double {
        let place = Dictionary(uniqueKeysWithValues: vertices.map { ($0.id, SIMD3($0.position.x, $0.position.y, $0.position.z)) }), all = corners
        return faces.reduce(0) { sum, face in
            let p = all[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].compactMap { place[$0.vertexID] }
            return sum + (1..<(p.count - 1)).reduce(0) { $0 + simd_dot(p[0], simd_cross(p[$1], p[$1 + 1])) } / 6
        }
    }
}
