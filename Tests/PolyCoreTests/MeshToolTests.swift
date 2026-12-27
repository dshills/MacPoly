@testable import PolyCore
import PolyAutomation
import PolyGeometry
import simd
import XCTest

/// Textures and colors here are linear in the position. On a flat sheet every
/// corner of a result must therefore still match the place where it ended up.
private func texture(_ p: SIMD3<Double>) -> SIMD2<Float> { [Float(0.31 * p.x + 0.11 * p.z + 0.5), Float(0.27 * p.z - 0.07 * p.x + 0.5)] }
private func tint(_ p: SIMD3<Double>) -> SIMD4<Float> { [Float(0.4 + 0.1 * p.x), Float(0.5 + 0.1 * p.z), 0.25, 1] }

extension MeshHandle {
    func dressed() throws -> MeshHandle {
        let places = corners.map { position($0.vertexID) }
        return try replacingUVLayer(activeUVLayerID, coordinates: places.map(texture))
            .addingUVLayer(name: "Detail", coordinates: places.map { texture($0) * 3 })
            .activatingUVLayer(activeUVLayerID)
            .addingColorLayer(name: "Tint", colors: places.map(tint))
    }

    func edge(_ a: UInt64, _ b: UInt64) -> PGEdgeRecord? { edges.first { ($0.v0 == a && $0.v1 == b) || ($0.v0 == b && $0.v1 == a) } }
    func vertex(at p: SIMD3<Double>) throws -> UInt64 { try XCTUnwrap(vertices.first { simd_distance(position($0.id), p) < 1e-9 }).id }
    func edge(from a: SIMD3<Double>, to b: SIMD3<Double>) throws -> UInt64 { try XCTUnwrap(edge(vertex(at: a), vertex(at: b))).id }
    var signedVolume: Double {
        faces.reduce(0) { sum, face in
            let p = loop(face).map { position($0.vertexID) }
            return sum + (1..<(p.count - 1)).reduce(0) { $0 + simd_dot(p[0], simd_cross(p[$1], p[$1 + 1])) / 6 }
        }
    }

    func run(_ tool: MeshTool, _ domain: ComponentDomain, _ ids: [UInt64], _ values: [String: Double] = [:]) throws -> MeshToolOutput {
        try apply(tool, MeshToolValues(values), domain: domain, ids: ids, world: matrix_identity_double4x4, pivot: .zero)
    }
}

func assertTextures(_ mesh: MeshHandle, _ label: String = "", file: StaticString = #filePath, line: UInt = #line) throws {
    let detail = try XCTUnwrap(mesh.uvCoordinates(layerID: XCTUnwrap(mesh.uvLayers.first { $0.name == "Detail" }).id))
    let colors = try XCTUnwrap(mesh.cornerColors())
    for (i, corner) in mesh.corners.enumerated() {
        let p = mesh.position(corner.vertexID)
        let off = max(simd_distance(SIMD2(corner.uv.x, corner.uv.y), texture(p)), simd_distance(detail[i], texture(p) * 3), simd_distance(colors[i], tint(p)))
        if off > 2e-5 { return XCTFail("\(label): corner at \(p) is off by \(off)", file: file, line: line) }
    }
}

/// A sheet of quads, a hexagon and triangles.
func mixedSheet() throws -> MeshHandle {
    let points: [SIMD3<Double>] = [[0,0,0], [1,0,0], [2,0,0], [3,0,0], [0,0,1], [1,0,1], [2,0,1], [3,0,1], [0,0,2], [1,0,2], [2,0,2], [3,0,2], [0.5,0,3], [2.5,0,3]]
    let faces: [[UInt32]] = [[0,4,5,1], [1,5,6,2], [2,6,3], [6,7,3], [4,8,9,5], [5,9,10,6], [6,10,11,7], [8,12,13,11,10,9]]
    return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0 }).get().mesh
}

func assertSound(_ mesh: MeshHandle, _ label: String = "", file: StaticString = #filePath, line: UInt = #line) throws {
    let check = mesh.validate()
    XCTAssertTrue(check.isValid, "\(label): \(check.diagnostics.first?.message ?? "")", file: file, line: line)
}

final class MeshBevelShapeTests: XCTestCase {
    private let profiles = [0, 0.1, 0.25, 0.4, 0.5, 0.7, 1]

    func testEdgesOfAFlatSheetKeepAreaAndTextures() throws {
        for (name, mesh, hub) in [("grid", MeshHandle.plane(segX: 4, segZ: 4), SIMD3<Double>.zero), ("mixed", try mixedSheet(), [2, 0, 1])] {
            let mesh = try mesh.dressed()
            let all = mesh.edges(at: try mesh.vertex(at: hub)).sorted()
            let corner3 = name == "mixed" ? try mesh.vertex(at: [3, 0, 0]) : nil
            for count in 1...all.count { for profile in profiles { for segments: UInt32 in [1, 2, 3, 9] { for corner in MeshBevelCorner.allCases {
                let label = "\(name), \(count) edges, profile \(profile), \(segments) segments, \(corner)"
                do {
                    let out = try mesh.bevel(.edge, ids: Array(all.prefix(count)), width: 0.1, segments: segments, profile: profile, corner: corner).result.mesh
                    try assertSound(out, label)
                    // One edge of the mixed sheet ends on a corner of the open border, which the bevel trims.
                    let trims = all.prefix(count).contains { mesh.findEdge(id: $0).map { [$0.v0, $0.v1] }?.contains(corner3 ?? 0) ?? false }
                    XCTAssertLessThanOrEqual(out.totalArea, mesh.totalArea + 1e-9, label)
                    XCTAssertGreaterThan(out.totalArea, mesh.totalArea - (trims ? 0.0201 : 1e-9), label)
                    XCTAssertEqual(try out.tJunctions(), 0, label)
                    try assertTextures(out, label)
                } catch { XCTFail("\(label): \(error.localizedDescription)") }
            } } } }
        }
    }

    func testClosedSolidStaysClosedAndGrowsWithTheProfile() throws {
        let cube = try MeshHandle.cube().dressed()
        for domain in [ComponentDomain.edge, .vertex] {
            let ids = domain == .edge ? cube.edges.map(\.id) : cube.vertices.map(\.id)
            for segments: UInt32 in [2, 3, 4, 7, 16] { for corner in MeshBevelCorner.allCases {
                var last = 0.0
                for profile in profiles {
                    let label = "\(domain), profile \(profile), \(segments) segments, \(corner)"
                    do {
                        let made = try cube.bevel(domain, ids: ids, width: 0.4, segments: segments, profile: profile, corner: corner)
                        try assertSound(made.result.mesh, label)
                        XCTAssertTrue(try made.result.mesh.borderEdges().isEmpty, label)
                        let volume = made.result.mesh.signedVolume
                        XCTAssertGreaterThan(volume, last, label)
                        XCTAssertLessThan(volume, 8 + 1e-9, label)
                        last = volume
                        XCTAssertEqual(Set(made.sources.map(\.vertexID)), Set(made.result.remap.createdVertices), label)
                    } catch { XCTFail("\(label): \(error.localizedDescription)") }
                }
                // A square profile gives the shape back, when a point falls on the corner.
                if domain == .edge, segments % 2 == 0, corner != .flat { XCTAssertEqual(last, 8, accuracy: 1e-6, "\(domain) \(segments) \(corner)") }
            } }
        }
    }

    func testVerticesOfSheetsRoundInPlace() throws {
        for (name, mesh) in [("grid", MeshHandle.plane(segX: 3, segZ: 3)), ("mixed", try mixedSheet()), ("wheel", try wheelMesh(sides: 7, open: true))] {
            let mesh = try mesh.dressed()
            for vertex in mesh.vertices { for profile in profiles { for segments: UInt32 in [1, 2, 5] {
                let label = "\(name), vertex \(vertex.id), profile \(profile), \(segments) segments"
                do {
                    let made = try mesh.bevel(.vertex, ids: [vertex.id], width: 0.1, segments: segments, profile: profile)
                    try assertSound(made.result.mesh, label)
                    XCTAssertEqual(try made.result.mesh.tJunctions(), 0, label)
                    try assertTextures(made.result.mesh, label)
                    XCTAssertNil(made.result.mesh.findVertex(id: vertex.id), label)
                    if try !mesh.borderEdges().contains(where: { $0.v0 == vertex.id || $0.v1 == vertex.id }) {
                        XCTAssertEqual(made.result.mesh.totalArea, mesh.totalArea, accuracy: 1e-9, label)
                    }
                } catch {
                    // On the straight side of the hexagon a bulging curve needs a point in the middle.
                    XCTAssertTrue(name == "mixed" && profile > 0.5 && segments == 5 && error.localizedDescription.contains("even number of segments"), "\(label): \(error.localizedDescription)")
                }
            } } }
        }
    }

    func testSeamsCreasesAndMaterialsStay() throws {
        var mesh = try MeshHandle.plane(segX: 4, segZ: 4).dressed()
        let chain = [try mesh.edge(from: [-0.5, 0, 0], to: [0, 0, 0]), try mesh.edge(from: [0, 0, 0], to: [0.5, 0, 0])]
        let outside = try mesh.edge(from: [0, 0, 0], to: [0, 0, 0.5])
        mesh = try mesh.setEdgeFlags(edgeIDs: chain + [outside], setFlags: UInt32(PG_EDGE_SEAM.rawValue)).get().mesh.settingCreases(edgeIDs: chain + [outside], weights: [0.5, 0.5, 0.75])
        mesh = try mesh.setFaceAttributes(faceIDs: mesh.faces.map(\.id), materialSlot: 3).get().mesh
        let out = try mesh.bevel(.edge, ids: chain, width: 0.1, segments: 4).result.mesh
        let seams = out.edges.filter { $0.flags & UInt32(PG_EDGE_SEAM.rawValue) != 0 }
        XCTAssertEqual(seams.count, 3)
        XCTAssertTrue(seams.contains { $0.id == outside })
        XCTAssertTrue(out.faces.allSatisfy { $0.materialSlot == 3 })
    }

    func testRefusalsNameTheRightThing() throws {
        let cube = MeshHandle.cube()
        XCTAssertThrowsError(try cube.bevel(.vertex, ids: [cube.vertices[0].id], width: 5)) {
            XCTAssertTrue($0.localizedDescription.contains("too wide"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try cube.bevel(.edge, ids: [cube.edges[0].id], width: 0.1, segments: 33))
        XCTAssertThrowsError(try cube.bevel(.edge, ids: [cube.edges[0].id], width: 0.1, profile: 1.5))
        XCTAssertThrowsError(try cube.bevel(.vertex, ids: [], width: 0.1))
        XCTAssertThrowsError(try cube.bevel(.vertex, ids: [UInt64.max / 4], width: 0.1))
    }
}

final class MeshOpeningToolTests: XCTestCase {
    func testRipOpensALineAndFillClosesIt() throws {
        let mesh = try MeshHandle.plane(segX: 4, segZ: 4).dressed()
        let border = try mesh.borderEdges().count
        let line = [try mesh.edge(from: [-0.5, 0, 0], to: [0, 0, 0]), try mesh.edge(from: [0, 0, 0], to: [0.5, 0, 0])]
        for distance in [0.05, -0.05] {
            let out = try mesh.run(.rip, .edge, line, ["distance": distance])
            try assertSound(out.result.mesh)
            XCTAssertEqual(try out.result.mesh.borderEdges().count, border + 4)
            XCTAssertEqual(out.result.mesh.vertexCount, mesh.vertexCount + 1)
            XCTAssertEqual(out.result.remap.selectedResult.count, 2)
            try assertTextures(out.result.mesh, "rip \(distance)")
            let filled = try mesh.run(.rip, .edge, line, ["distance": distance, "fill": 1])
            try assertSound(filled.result.mesh)
            XCTAssertEqual(try filled.result.mesh.borderEdges().count, border)
            XCTAssertEqual(filled.result.mesh.totalArea, mesh.totalArea, accuracy: 1e-9)
            try assertTextures(filled.result.mesh, "rip fill \(distance)")
        }
        // The two sides move in opposite directions.
        let place = { (d: Double) in try mesh.run(.rip, .edge, line, ["distance": d]).result }
        let a = try place(0.05), b = try place(-0.05)
        XCTAssertEqual(a.mesh.position(a.remap.createdVertices[0]).z, -b.mesh.position(b.remap.createdVertices[0]).z, accuracy: 1e-12)
    }

    func testRipAtEveryVertexAndDirection() throws {
        for (name, mesh) in [("grid", MeshHandle.plane(segX: 4, segZ: 4)), ("mixed", try mixedSheet())] {
            let mesh = try mesh.dressed()
            for vertex in mesh.vertices { for direction in 0..<4 { for fill in [0.0, 1] {
                let label = "\(name) \(vertex.id) \(direction) fill \(fill)"
                let faces = Set(mesh.corners.filter { $0.vertexID == vertex.id }.map(\.id))
                do {
                    let out = try mesh.run(.rip, .vertex, [vertex.id], ["distance": 0.03, "direction": Double(direction), "fill": fill])
                    try assertSound(out.result.mesh, label)
                    try assertTextures(out.result.mesh, label)
                    // A tear that reaches the border opens the border too.
                    let border = Set(try mesh.borderEdges().flatMap { [$0.v0, $0.v1] })
                    if border.isDisjoint(with: mesh.edges(at: vertex.id).compactMap { mesh.findEdge(id: $0) }.flatMap { [$0.v0, $0.v1] }) {
                        XCTAssertEqual(out.result.remap.createdVertices.count, 1, label)
                    } else { XCTAssertTrue((1...3).contains(out.result.remap.createdVertices.count), label) }
                } catch {
                    XCTAssertEqual(faces.count, 1, "\(label): \(error.localizedDescription)")
                }
            } } }
        }
        let cube = MeshHandle.cube()
        let out = try cube.run(.rip, .vertex, [cube.vertices[0].id], ["distance": 0.1])
        XCTAssertEqual(try out.result.mesh.borderEdges().count, 4)
    }

    func testRipRefusals() throws {
        let mesh = MeshHandle.plane(segX: 4, segZ: 4)
        let hub = try mesh.vertex(at: .zero)
        XCTAssertThrowsError(try mesh.run(.rip, .edge, Array(mesh.edges(at: hub).prefix(3)))) { XCTAssertTrue($0.localizedDescription.contains("branches")) }
        XCTAssertThrowsError(try mesh.run(.rip, .edge, [mesh.edge(from: [0, 0, 0], to: [0.5, 0, 0])])) { XCTAssertTrue($0.localizedDescription.contains("cannot open")) }
        XCTAssertThrowsError(try mesh.run(.rip, .edge, [XCTUnwrap(mesh.borderEdges().first).id]))
        XCTAssertThrowsError(try mesh.run(.rip, .vertex, [hub], ["distance": 0]))
    }

    func testOffsetLoopsStayBesideTheSelection() throws {
        for (name, mesh, hub) in [("grid", MeshHandle.plane(segX: 4, segZ: 4), SIMD3<Double>.zero), ("mixed", try mixedSheet(), [2, 0, 1])] {
            let mesh = try mesh.dressed(), all = mesh.edges(at: try mesh.vertex(at: hub)).sorted()
            for count in 1...all.count {
                let ids = Array(all.prefix(count)), label = "\(name) \(count)"
                let out = try mesh.run(.offsetEdgeLoops, .edge, ids, ["width": 0.1])
                try assertSound(out.result.mesh, label)
                XCTAssertEqual(out.result.mesh.totalArea, mesh.totalArea, accuracy: 1e-9, label)
                XCTAssertEqual(try out.result.mesh.tJunctions(), 0, label)
                try assertTextures(out.result.mesh, label)
                XCTAssertTrue(ids.allSatisfy { out.result.mesh.findEdge(id: $0) != nil }, label)
                XCTAssertFalse(out.result.remap.selectedResult.isEmpty, label)
            }
            XCTAssertThrowsError(try mesh.run(.offsetEdgeLoops, .edge, [all[0]], ["width": 40])) { XCTAssertTrue($0.localizedDescription.contains("largest offset")) }
        }
        let cube = MeshHandle.cube()
        let ring = try cube.selectLoop(startEdgeID: cube.edges[0].id).get()
        let out = try cube.run(.offsetEdgeLoops, .edge, ring, ["width": 0.2]).result.mesh
        try assertSound(out)
        XCTAssertTrue(try out.borderEdges().isEmpty)
        XCTAssertEqual(out.signedVolume, 8, accuracy: 1e-9)
    }

    func testSolidifyMakesClosedPanels() throws {
        let sheet = try mixedSheet().dressed()
        for thickness in [0.1, -0.1] {
            let whole = try sheet.run(.solidifyFaces, .face, sheet.faces.map(\.id), ["thickness": thickness]).result
            try assertSound(whole.mesh)
            XCTAssertTrue(try whole.mesh.borderEdges().isEmpty)
            XCTAssertEqual(whole.mesh.signedVolume, sheet.totalArea * 0.1, accuracy: 1e-9)
            try assertTextures(whole.mesh, "solid \(thickness)")
            XCTAssertEqual(Set(whole.remap.selectedResult), Set(whole.mesh.faces.map(\.id)))

            // Part of a closed box: the rest keeps its own hole, and the panel is closed.
            let cube = MeshHandle.cube(), panel = [cube.faces[0].id, cube.faces[1].id, cube.faces[2].id]
            let part = try cube.run(.solidifyFaces, .face, panel, ["thickness": thickness]).result.mesh
            try assertSound(part)
            let open = try part.borderEdges().count
            let around = cube.edges.filter { edge in
                let uses = cube.faces.filter { f in cube.loop(f).contains { $0.edgeID == edge.id } }.map(\.id)
                return uses.filter(panel.contains).count == 1
            }
            XCTAssertEqual(open, around.count)
        }
        let one = MeshHandle.cube()
        XCTAssertThrowsError(try one.run(.solidifyFaces, .face, [one.faces[0].id], ["thickness": 0]))
    }

    private func crossing(depth: Double = 0) throws -> (MeshHandle, [UInt64]) {
        let floor = MeshHandle.plane(width: 4, depth: 4, segX: 2, segZ: 2), wall = MeshHandle.cube(size: [1, 1, 1])
        let joined = try floor.join(secondary: wall, secondaryToPrimary: Transform(translation: [0.3, depth, 0.2]).matrix, materialSlotOffset: 0).get().mesh
        let known = Set(floor.faces.map(\.id))
        return (joined, joined.faces.map(\.id).filter { !known.contains($0) })
    }

    func testIntersectCutsBothSurfaces() throws {
        let (mesh, box) = try crossing()
        XCTAssertEqual(box.count, 6)
        let dressed = try mesh.dressed(), border = try mesh.borderEdges().count
        for ids in [box, mesh.faces.map(\.id).filter { !box.contains($0) }] {
            let out = try dressed.run(.intersect, .face, ids)
            try assertSound(out.result.mesh)
            XCTAssertEqual(out.result.mesh.totalArea, mesh.totalArea, accuracy: 1e-9)
            XCTAssertEqual(try out.result.mesh.borderEdges().count, border)
            try assertTextures(out.result.mesh, "intersect")
            XCTAssertGreaterThanOrEqual(out.result.remap.selectedResult.count, 8)
            for id in out.result.remap.selectedResult {
                let e = try XCTUnwrap(out.result.mesh.findEdge(id: id))
                XCTAssertEqual(out.result.mesh.position(e.v0).y, 0, accuracy: 1e-9)
            }
            let made = Set(out.result.remap.createdVertices)
            XCTAssertEqual(Set(out.sources.map(\.vertexID)), made)
            let apart = try dressed.run(.intersect, .face, ids, ["separate": 1])
            try assertSound(apart.result.mesh)
            XCTAssertGreaterThan(try apart.result.mesh.borderEdges().count, border)
            try assertTextures(apart.result.mesh, "separate")
        }
        let within = try dressed.run(.intersect, .face, mesh.faces.map(\.id), ["within": 1])
        XCTAssertEqual(within.result.mesh.totalArea, mesh.totalArea, accuracy: 1e-9)
        XCTAssertThrowsError(try mesh.run(.intersect, .face, mesh.faces.map(\.id)))
        let (far, off) = try crossing(depth: 5)
        XCTAssertThrowsError(try far.run(.intersect, .face, off)) { XCTAssertTrue($0.localizedDescription.contains("do not cross")) }
    }
}

final class MeshReducingToolTests: XCTestCase {
    func testCollapseEdgesAndFaces() throws {
        for (name, mesh) in [("grid", MeshHandle.plane(segX: 4, segZ: 4)), ("mixed", try mixedSheet())] {
            let mesh = try mesh.dressed(), border = Set(try mesh.borderEdges().flatMap { [$0.v0, $0.v1] })
            for edge in mesh.edges where !border.contains(edge.v0) && !border.contains(edge.v1) {
                let out = try mesh.run(.collapse, .edge, [edge.id])
                try assertSound(out.result.mesh, name)
                XCTAssertEqual(out.result.mesh.vertexCount, mesh.vertexCount - 1, name)
                XCTAssertEqual(out.result.mesh.totalArea, mesh.totalArea, accuracy: 1e-9, name)
                try assertTextures(out.result.mesh, name)
                XCTAssertEqual(out.result.remap.selectedResult.count, 1)
                let shares = out.sources.filter { $0.vertexID == out.result.remap.selectedResult[0] }
                XCTAssertEqual(shares.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-12)
                XCTAssertEqual(Set(shares.map(\.sourceID)), [edge.v0, edge.v1])
            }
        }
        let grid = try MeshHandle.plane(segX: 5, segZ: 5).dressed()
        let middle = try XCTUnwrap(grid.faces.first { f in grid.loop(f).allSatisfy { simd_length(grid.position($0.vertexID)) < 0.5 } })
        let out = try grid.run(.collapse, .face, [middle.id]).result.mesh
        try assertSound(out)
        XCTAssertEqual(out.vertexCount, grid.vertexCount - 3)
        try assertTextures(out)
        let tetra = try fanMesh(sides: 3, height: 1)
        XCTAssertThrowsError(try tetra.run(.collapse, .face, tetra.faces.map(\.id)))
    }

    func testDissolveFlatAreasKeepsShapeAndBorders() throws {
        let sheet = try mixedSheet().dressed()
        let out = try sheet.run(.dissolveFlat, .face, []).result
        try assertSound(out.mesh)
        XCTAssertEqual(out.mesh.faceCount, 1)
        XCTAssertEqual(out.mesh.vertexCount, 6)
        XCTAssertEqual(out.mesh.totalArea, sheet.totalArea, accuracy: 1e-9)
        try assertTextures(out.mesh)

        let box = try MeshHandle.cube().subdivideFaces(faceIDs: nil, cuts: 3).get()
        let simple = try box.run(.dissolveFlat, .face, []).result.mesh
        try assertSound(simple)
        XCTAssertEqual(simple.faceCount, 6)
        XCTAssertEqual(simple.vertexCount, 8)
        XCTAssertEqual(simple.signedVolume, 8, accuracy: 1e-9)

        let half = sheet.faces.prefix(4).map(\.id)
        let painted = try sheet.setFaceAttributes(faceIDs: half, materialSlot: 1).get().mesh
        XCTAssertEqual(try painted.run(.dissolveFlat, .face, []).result.mesh.faceCount, 2)
        XCTAssertEqual(try painted.run(.dissolveFlat, .face, [], ["keepBorders": 0]).result.mesh.faceCount, 1)
        XCTAssertThrowsError(try MeshHandle.cube().run(.dissolveFlat, .face, []))
    }

    func testReduceSubdivisionUndoesSubdivision() throws {
        for (name, mesh) in [("cube", MeshHandle.cube()), ("grid", MeshHandle.plane(segX: 3, segZ: 2))] {
            var fine = mesh
            for levels in 1...3 {
                fine = try fine.subdivideFaces(faceIDs: nil, cuts: 1).get()
                let dressed = try fine.dressed()
                let out = try dressed.run(.reduceSubdivision, .face, [], ["levels": Double(levels)]).result
                try assertSound(out.mesh, name)
                XCTAssertEqual(out.mesh.faceCount, mesh.faceCount, "\(name) \(levels)")
                XCTAssertEqual(out.mesh.vertexCount, mesh.vertexCount, "\(name) \(levels)")
                XCTAssertEqual(out.mesh.totalArea, mesh.totalArea, accuracy: 1e-9)
                try assertTextures(out.mesh, name)
            }
        }
        XCTAssertThrowsError(try MeshHandle.cube().run(.reduceSubdivision, .face, []))
    }

    func testTrianglesToQuads() throws {
        let sheet = try MeshHandle.plane(segX: 4, segZ: 4).commitTriangulate().get().mesh.dressed()
        let out = try sheet.run(.trianglesToQuads, .face, []).result.mesh
        XCTAssertEqual(out.faceCount, 16)
        try assertTextures(out)
        XCTAssertThrowsError(try MeshHandle.cube().run(.trianglesToQuads, .face, []))
    }

    func testPushPullAndShearMoveOnlyTheSelection() throws {
        let cube = MeshHandle.cube(), top = try XCTUnwrap(cube.faces.first { cube.faceNormal(faceID: $0.id).y > 0.9 })
        let chosen = Set(cube.loop(top).map(\.vertexID))
        let out = try cube.run(.pushPull, .face, [top.id], ["distance": 0.5]).result.mesh
        for v in cube.vertices {
            let before = cube.position(v.id), grown = simd_length(out.position(v.id)) - simd_length(before)
            XCTAssertEqual(grown, chosen.contains(v.id) ? 0.5 : 0, accuracy: 1e-12)
        }
        let lean = try cube.run(.shear, .face, [top.id], ["angle": 45, "axis": 0, "across": 1]).result.mesh
        for id in chosen { XCTAssertEqual(lean.position(id).x, cube.position(id).x + 1, accuracy: 1e-12) }
        XCTAssertThrowsError(try cube.run(.shear, .face, [top.id], ["axis": 1, "across": 1]))
        let sheet = MeshHandle.plane(segX: 2, segZ: 2)
        XCTAssertThrowsError(try sheet.run(.shear, .face, sheet.faces.map(\.id))) { XCTAssertTrue($0.localizedDescription.contains("flat along Y"), $0.localizedDescription) }
        // Far past the center everything would meet in one point.
        XCTAssertThrowsError(try cube.run(.pushPull, .face, cube.faces.map(\.id), ["distance": -100]))
    }
}

final class MeshToolOperationTests: XCTestCase {
    private func scene(_ mesh: MeshHandle, _ edit: (inout MeshObjectData, inout DocumentSnapshot) -> Void = { _, _ in }) -> (DocumentSnapshot, ObjectID) {
        var snapshot = DocumentSnapshot.makeEmpty()
        var data = MeshObjectData(meshID: mesh.meshID)
        edit(&data, &snapshot)
        let object = SceneObject(name: "Shape", collectionID: snapshot.rootCollectionID, kind: .mesh(data))
        snapshot.meshes[mesh.meshID] = mesh
        snapshot.objects[object.id] = object
        snapshot.objectOrder.append(object.id)
        snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(object.id)
        return (snapshot, object.id)
    }

    private func selecting(_ ids: [UInt64], _ domain: ComponentDomain, on object: ObjectID) -> SelectionState {
        var selection = SelectionState(mode: .edit, domain: domain, selectedObjectIDs: [object], activeObjectID: object)
        var components = MeshComponentSelection()
        components[domain] = Set(ids)
        selection.setComponents(components, for: object)
        return selection
    }

    /// Something on a triangulated or subdivided sheet that every tool accepts.
    private func example(_ tool: MeshTool) throws -> (MeshHandle, ComponentDomain, [UInt64]) {
        let sheet = MeshHandle.plane(segX: 4, segZ: 4)
        switch tool {
        case .bevelVertices: return (sheet, .vertex, [try sheet.vertex(at: .zero)])
        case .rip, .collapse: return (sheet, .edge, [try sheet.edge(from: [-0.5, 0, 0], to: .zero), try sheet.edge(from: .zero, to: [0.5, 0, 0])])
        case .offsetEdgeLoops, .deleteLoop: return (sheet, .edge, [try sheet.edge(from: .zero, to: [0.5, 0, 0])])
        case .trianglesToQuads: let mesh = try sheet.commitTriangulate().get().mesh; return (mesh, .face, mesh.faces.map(\.id))
        case .intersect:
            let floor = MeshHandle.plane(width: 4, depth: 4), known = Set(floor.faces.map(\.id))
            let mesh = try floor.join(secondary: .cube(size: [1, 1, 1]), secondaryToPrimary: matrix_identity_double4x4, materialSlotOffset: 0).get().mesh
            return (mesh, .face, mesh.faces.map(\.id).filter { !known.contains($0) })
        case .dissolveFlat, .reduceSubdivision, .solidifyFaces, .wireframeFaces, .pushPull, .shear: return (sheet, .face, sheet.faces.map(\.id))
        }
    }

    @MainActor
    func testEveryToolPreviewsFromTheStartAndUndoesInOneStep() throws {
        let registry = CommandRegistry.makeStandard()
        for tool in MeshTool.allCases {
            let (mesh, domain, ids) = try example(tool), (snapshot, object) = scene(mesh)
            let selection = selecting(ids, domain, on: object)
            XCTAssertEqual(registry.evaluateAvailability(commandID: tool.commandID, context: CommandContext(mode: .edit, domain: domain, selection: selection)), .enabled, tool.rawValue)
            let history = TransactionHistory(initialSnapshot: snapshot, initialSelection: selection)
            guard case .success = history.beginPreview(label: tool.title) else { return XCTFail(tool.rawValue) }
            var values = snapshot.startingValues(tool, for: selection)
            let expected = try MeshEditOperation.tool(tool, values).preview(in: history)
            // Drag somewhere else and back. The last preview must match the first.
            if let parameter = tool.parameters.first(where: \.isContinuous) {
                values[parameter] = parameter.initial * 0.5
                _ = try MeshEditOperation.tool(tool, values).preview(in: history)
                values[parameter] = parameter.initial
            }
            _ = try MeshEditOperation.tool(tool, values).preview(in: history)
            XCTAssertTrue(history.commitPreview(policy: .warn).isCommitted, tool.rawValue)
            guard case .batch(let commands, _) = expected.command, case .replaceMesh(let id, let first, _, _)? = commands.first else { return XCTFail(tool.rawValue) }
            XCTAssertEqual(history.committedSnapshot.meshes[id]?.contentHashHex, first.contentHashHex, tool.rawValue)
            XCTAssertNotEqual(first.contentHashHex, mesh.contentHashHex, tool.rawValue)
            XCTAssertGreaterThan(history.currentSelection.totalComponentCount, 0, tool.rawValue)
            XCTAssertEqual(try history.undo().get(), tool.title)
            XCTAssertEqual(history.committedSnapshot, snapshot, tool.rawValue)
            XCTAssertEqual(history.currentSelection, selection, tool.rawValue)
        }
    }

    func testSkinWeightsAndShapeKeysFollowEveryTool() throws {
        let joints = [JointNode(name: "A"), JointNode(name: "B")]
        let rig = SkeletonResource(joints: joints)
        for tool in MeshTool.allCases {
            let (mesh, domain, ids) = try example(tool)
            var weights: [UInt64: VertexSkinInfluence] = [:], deltas: [UInt64: SIMD3<Double>] = [:]
            for v in mesh.vertices {
                let share = Float(0.5 + 0.2 * mesh.position(v.id).x)
                weights[v.id] = VertexSkinInfluence(jointIndices: [0, 1, 0, 0], weights: [share, 1 - share, 0, 0])
                deltas[v.id] = [0, 1, 0]
            }
            let key = ShapeKey(name: "Up", vertexDeltas: deltas)
            let (snapshot, object) = scene(mesh) { data, snapshot in
                snapshot.skeletons[rig.id] = rig
                data.skinBinding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights)
                data.shapeKeys = [key]
            }
            let selection = selecting(ids, domain, on: object)
            let output = try MeshEditOperation.tool(tool, snapshot.startingValues(tool, for: selection)).prepare(label: tool.title, snapshot: snapshot, selection: selection)
            let history = TransactionHistory(initialSnapshot: snapshot, initialSelection: selection)
            XCTAssertTrue(history.commit(command: output.command).isCommitted, tool.rawValue)
            let data = try XCTUnwrap(history.committedSnapshot.objects[object]?.kind.meshData)
            let after = try XCTUnwrap(history.committedSnapshot.meshes[data.meshID]), final = Set(after.vertices.map(\.id))
            XCTAssertEqual(Set(try XCTUnwrap(data.skinBinding).vertexWeights.keys), final, tool.rawValue)
            XCTAssertEqual(data.shapeKeys.map(\.id), [key.id], tool.rawValue)
            XCTAssertEqual(Set(data.shapeKeys[0].vertexDeltas.keys), final, tool.rawValue)
            XCTAssertTrue(data.shapeKeys[0].vertexDeltas.values.allSatisfy { simd_distance($0, [0, 1, 0]) < 1e-9 }, tool.rawValue)
            XCTAssertEqual(try history.undo().get(), tool.title)
            XCTAssertEqual(history.committedSnapshot, snapshot, tool.rawValue)
        }
    }

    func testToolsExplainWhatToSelect() throws {
        let (snapshot, object) = scene(MeshHandle.cube())
        for tool in MeshTool.allCases where !tool.takesAll {
            for domain in ComponentDomain.allCases {
                let selection = selecting([], domain, on: object)
                XCTAssertEqual(tool.refusal(selection), tool.prompt)
                XCTAssertThrowsError(try MeshEditOperation.tool(tool).prepare(label: "", snapshot: snapshot, selection: selection))
            }
            XCTAssertNotNil(tool.refusal(SelectionState(mode: .object, selectedObjectIDs: [object], activeObjectID: object)))
        }
    }

    func testValuesStayInRange() {
        for tool in MeshTool.allCases {
            XCTAssertEqual(Set(tool.parameters.map(\.id)).count, tool.parameters.count)
            var values = MeshToolValues()
            for parameter in tool.parameters {
                XCTAssertEqual(parameter.clamped(parameter.initial), parameter.initial, "\(tool) \(parameter.id)")
                XCTAssertEqual(values[parameter], parameter.initial)
                values[parameter] = .nan
                XCTAssertEqual(values[parameter], parameter.initial)
                values[parameter] = 1e30
                XCTAssertEqual(parameter.clamped(values[parameter]), values[parameter])
            }
            XCTAssertEqual(MeshTool(commandID: tool.commandID), tool)
        }
        XCTAssertEqual(MeshTool.offsetEdgeLoops.snakeName, "offset_edge_loops")
    }
}
