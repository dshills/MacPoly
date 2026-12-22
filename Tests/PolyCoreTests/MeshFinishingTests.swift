import XCTest
import PolyGeometry
import PolyCore

final class MeshFinishingTests: XCTestCase {
    func testAreaAngleAndCombinedWeightsRespectSplitBoundaries() throws {
        let input = try MeshHandle.buildFromRaw(
            positions: [SIMD3(0,0,0), SIMD3(2,0,0), SIMD3(2,3,0), SIMD3(0,3,0), SIMD3(2,0,1), SIMD3(0,0,1)],
            faceCornerCounts: [4,4], faceVertexIndices: [0,1,2,3, 1,0,5,4], faceMaterialSlots: [3,7]
        ).get().mesh
        let initial = input.contentHashHex
        let sharp = try input.weightedNormals(.init(keepSharp: true)).get().mesh
        XCTAssertEqual(sharp.corners[0].splitNormal.z, 1)
        XCTAssertEqual(sharp.corners[5].splitNormal.y, 1)
        for mode in WeightedNormalSettings.Mode.allCases {
            let result = try input.weightedNormals(.init(mode: mode, keepSharp: false)).get().mesh
            XCTAssertEqual(result.validate().status, .ok)
            XCTAssertEqual(result.corners.map(\.id), input.corners.map(\.id))
            XCTAssertEqual(result.faces.map(\.materialSlot), [3,7])
            for i in [0, 1, 4, 5] {
                let c = result.corners[i]
                XCTAssertNotEqual(c.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue), 0)
                let normal = c.splitNormal
                XCTAssertEqual(normal.z / normal.y, mode == .cornerAngle ? 1 : 3, accuracy: 1e-6)
            }
        }
        let biased = try input.weightedNormals(.init(weight: 60, keepSharp: false)).get().mesh
        let n = biased.corners[0].splitNormal
        XCTAssertEqual(n.z / n.y, 15, accuracy: 1e-5)
        XCTAssertEqual(input.contentHashHex, initial)
        XCTAssertThrowsError(try input.weightedNormals(.init(weight: .nan)).get())
        XCTAssertThrowsError(try input.weightedNormals(.init(threshold: -1)).get())
    }

    func testWeldAcrossIslandsPreservesSeamsAndConnectedOnlySkipsGap() throws {
        let uv: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1),
                                  SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
        let raw = try MeshHandle.buildFromRaw(
            positions: [SIMD3(-1,0,0), SIMD3(0,0,0), SIMD3(0,1,0), SIMD3(-1,1,0),
                        SIMD3(0.01,0,0), SIMD3(1,0,0), SIMD3(1,1,0), SIMD3(0.01,1,0)],
            faceCornerCounts: [4,4], faceVertexIndices: [0,1,2,3, 4,5,6,7], cornerUVs: uv,
            cornerNormals: Array(repeating: SIMD3(0,0,1), count: 8), faceMaterialSlots: [3,7]
        ).get().mesh
        let seam = UInt32(PG_EDGE_SEAM.rawValue)
        let mesh = try raw.setEdgeFlags(edgeIDs: [raw.corners[7].edgeID], setFlags: seam).get().mesh
        let unchanged = try mesh.weld(.init(distance: 0.02, connectedOnly: true)).get().mesh
        XCTAssertEqual(unchanged.contentHashHex, mesh.contentHashHex)
        let welded = try mesh.weld(.init(distance: 0.02)).get().mesh
        XCTAssertEqual(welded.validate().status, .ok)
        XCTAssertEqual(welded.vertices.count, 6)
        XCTAssertEqual(welded.edges.count, 7)
        XCTAssertEqual(welded.faces.map(\.materialSlot), [3,7])
        XCTAssertEqual(welded.edges.filter { $0.flags & seam != 0 }.map(\.id), [mesh.corners[1].edgeID])
        XCTAssertEqual(welded.vertices[1].position.x, 0.005, accuracy: 1e-12)
        XCTAssertEqual(welded.corners[1].vertexID, welded.corners[4].vertexID)
        for (ci, corner) in welded.corners.enumerated() {
            XCTAssertEqual(corner.id, mesh.corners[ci].id)
            XCTAssertEqual(corner.uv.x, uv[ci].x)
            XCTAssertEqual(corner.uv.y, uv[ci].y)
            XCTAssertNotEqual(corner.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue), 0)
        }
        XCTAssertEqual(mesh.vertices.count, 8)
        XCTAssertThrowsError(try mesh.weld(.init(distance: -1)).get())
    }

    func testConnectedWeldCollapsesShortEdge() throws {
        let raw = try MeshHandle.buildFromRaw(
            positions: [SIMD3(0,0,0), SIMD3(0.01,0,0), SIMD3(1,1,0), SIMD3(0,1,0)],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3]
        ).get().mesh
        let welded = try raw.weld(.init(distance: 0.02, connectedOnly: true)).get().mesh
        XCTAssertEqual(welded.validate().status, .ok)
        XCTAssertEqual(welded.vertices.count, 3)
        XCTAssertEqual(welded.corners.count, 3)
        XCTAssertEqual(welded.vertices[0].position.x, 0.005, accuracy: 1e-12)
        XCTAssertEqual(welded.faces[0].id, raw.faces[0].id)
    }
}

extension MeshFinishingTests {
    func testExactWeldPreservesLoosePointsAndRemapsCornerLayers() throws {
        let raw = try MeshHandle.buildFromRaw(
            positions: [[0,0,0],[1,0,0],[1,1,0],[0,1,0],[0,0,0],[4,5,6],[1e-7,0,0]],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3]
        ).get().mesh
        let colors = (0..<4).map { SIMD4<Float>(Float($0)/4, 0, 1, 1) }
        let mesh = try raw.addingUVLayer(name: "Detail", coordinates: [[0,1],[1,0],[1,1],[0,0]])
            .addingColorLayer(name: "Paint", colors: colors)
        let result = try mesh.weldByDistance(distance: 0).get()
        XCTAssertEqual(result.remap.mergedCount, 1)
        XCTAssertEqual(result.mesh.vertexCount, 6)
        XCTAssertEqual(result.mesh.uvLayers, mesh.uvLayers)
        XCTAssertEqual(result.mesh.uvCoordinates(), mesh.uvCoordinates())
        XCTAssertEqual(result.mesh.cornerColors(), colors)
        XCTAssertTrue(result.mesh.validate().isValid)
        let close = try mesh.weldByDistance(distance: 1e-6).get()
        XCTAssertEqual(close.remap.mergedCount, 2)
        XCTAssertEqual(close.mesh.vertices[0].position.x, 1e-7/3, accuracy: 1e-15)
        let limited = try mesh.weldByDistance(vertexIDs: [mesh.vertices[0].id,mesh.vertices[6].id], distance: 1e-6).get()
        XCTAssertEqual(limited.remap.mergedCount, 1)
    }

    func testNoWeldDoesNotCreateHistoryEntry() {
        let doc = DocumentSnapshot.makeDefault()
        var selection = doc.defaultInitialSelection
        selection.mode = .edit
        selection.domain = .vertex
        XCTAssertThrowsError(try MeshEditOperation.weld(distance: 0).prepare(label: "Weld", snapshot: doc, selection: selection))
    }
}

extension MeshFinishingTests {
    func testBridgeCutsTwistAndSecondaryLayers() throws {
        let tube = MeshHandle.cylinder(segments: 8, capEnds: false)
        let pair = try tube.join(secondary: tube, secondaryToPrimary: Transform(translation: [0,3,0]).matrix).get().mesh
        let tint = SIMD4<Float>(0.2,0.3,0.8,1)
        let mesh = try pair.addingUVLayer(name: "Decal", coordinates: Array(repeating: [2,3], count: pair.cornerCount))
            .addingColorLayer(name: "Ink", colors: Array(repeating: tint, count: pair.cornerCount))
        let y = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.position.y) })
        func rim(_ h: Double) -> [UInt64] {
            mesh.edges.filter { y[$0.v0] == h && y[$0.v1] == h }.map(\.id)
        }
        let a = rim(1), b = rim(2)
        XCTAssertEqual(a.count, 8)
        let result = try mesh.bridgeLoops(loopAEdges: a, loopBEdges: b, cuts: 3).get()
        let joined = result.mesh
        XCTAssertEqual(result.remap.createdVertices.count, 24)
        XCTAssertEqual(result.remap.createdFaces.count, 32)
        XCTAssertEqual(result.remap.createdFaces, result.remap.selectedResult)
        XCTAssertEqual(Set(joined.vertices.suffix(24).map { $0.position.y }), [1.25,1.5,1.75])
        XCTAssertEqual(joined.uvLayers, mesh.uvLayers)
        XCTAssertEqual(Array(try XCTUnwrap(joined.uvCoordinates()).prefix(mesh.cornerCount)), mesh.uvCoordinates())
        XCTAssertEqual(Array(try XCTUnwrap(joined.cornerColors()).prefix(mesh.cornerCount)), mesh.cornerColors())
        XCTAssertEqual(joined.cornerColors()?.last, [1,1,1,1])
        XCTAssertTrue(joined.validate().isValid)
        let twisted = try mesh.bridgeLoops(loopAEdges: a, loopBEdges: b, twist: -1, cuts: 3).get()
        XCTAssertTrue(twisted.mesh.validate().isValid)
        XCTAssertEqual(twisted.remap.createdFaces.count, 64)
        XCTAssertEqual(try mesh.bridgeLoops(loopAEdges: a, loopBEdges: b, twist: 7, cuts: 3).get().mesh.contentHashHex,
                       twisted.mesh.contentHashHex)
        XCTAssertThrowsError(try mesh.bridgeLoops(loopAEdges: a, loopBEdges: b, cuts: 65).get())
        XCTAssertThrowsError(try mesh.bridgeLoops(loopAEdges: a, loopBEdges: a, cuts: 1).get())
        XCTAssertEqual(mesh.vertexCount, 32)
    }
}
