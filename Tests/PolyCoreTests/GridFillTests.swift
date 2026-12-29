import XCTest
import PolyCore
import PolyGeometry
import simd

final class GridFillTests: XCTestCase {
    private struct Oracle: Decodable {
        let label: String
        let span: UInt32
        let offset: Int32
        let simple, tube: Bool
        let contour, added: [SIMD3<Double>]
        let quads: [[Int]]
    }

    private func cases() throws -> [Oracle] {
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Fixtures/Parity/grid-fill.json")
        return try JSONDecoder().decode([Oracle].self, from: Data(contentsOf:file))
    }

    private func rim(_ row: Oracle) throws -> (MeshHandle,[UInt64]) {
        try rim(contour: row.contour, depth: row.tube ? 2 : nil)
    }

    private func rim(contour: [SIMD3<Double>], depth: Double?) throws -> (MeshHandle, [UInt64]) {
        let n = contour.count
        let outside = contour.map { p -> SIMD3<Double> in
            if let depth { return p - SIMD3(0, 0, depth) }
            return SIMD3(p.x*2,p.y*2,p.z)
        }
        var indices = [UInt32]()
        for i in 0..<n {
            let j = (i+1)%n
            indices += [UInt32(i), UInt32(n+i), UInt32(n+j), UInt32(j)]
        }
        let mesh = try MeshHandle.buildFromRaw(positions: contour + outside,
            faceCornerCounts:Array(repeating:4,count:n),faceVertexIndices:indices,
            cornerUVs:Array(repeating:[0.25,0.5],count:indices.count),
            cornerNormals:Array(repeating:[0,0,1],count:indices.count)).get().mesh
        let ids = Set(mesh.vertices.prefix(n).map(\.id))
        let edges = mesh.edges.filter { ids.contains($0.v0) && ids.contains($0.v1) }.map(\.id)
        return (mesh,edges)
    }

    func testBlenderRimsSpanOffsetInterpolationAndWinding() throws {
        let rows = try cases()
        XCTAssertEqual(rows.count,15)
        for row in rows {
            let (base,edges) = try rim(row)
            let result = try base.gridFill(edgeIDs:edges.reversed(),span:row.span,offset:row.offset,simple:row.simple)
            let mesh = result.mesh
            XCTAssertTrue(mesh.validate().isValid)
            XCTAssertEqual(mesh.meshID,base.meshID)
            XCTAssertEqual(mesh.vertexCount,base.vertexCount+row.added.count,row.label)
            XCTAssertEqual(mesh.faceCount,base.faceCount+row.quads.count,row.label)
            XCTAssertEqual(mesh.edgeCount-base.edgeCount,row.added.count+row.quads.count-1,row.label)
            let lookup = Dictionary(uniqueKeysWithValues:mesh.vertices.enumerated().map { ($1.id,$0) })
            let quads = mesh.faces.dropFirst(base.faceCount).map { face in
                (0..<face.cornerCount).map { lookup[mesh.corners[Int(face.cornerStart + $0)].vertexID]! }
            }
            XCTAssertEqual(quads,row.quads,row.label)
            XCTAssertEqual(result.remap.selectedResult,mesh.faces.dropFirst(base.faceCount).map(\.id))
            XCTAssertEqual(result.remap.createdVertices,mesh.vertices.dropFirst(base.vertexCount).map(\.id))
            XCTAssertEqual(result.remap.createdEdges,mesh.edges.dropFirst(base.edgeCount).map(\.id))
            var maxError = 0.0
            for (vertex, expected) in zip(mesh.vertices.dropFirst(base.vertexCount),row.added) {
                let p = vertex.position
                maxError = max(maxError, simd_distance(SIMD3(p.x,p.y,p.z),expected))
            }
            XCTAssertLessThan(maxError,1e-6,row.label)
            print("Grid fill \(row.label), maximum vertex deviation \(maxError)")
            let replay = try base.gridFill(edgeIDs:edges,span:row.span,
                offset:row.offset+Int32(edges.count),simple:row.simple)
            XCTAssertEqual(mesh,replay.mesh)
        }
    }

    func testSmoothFillMovesWithTheOpeningAndKeepsTheRimFixed() throws {
        let sample = try XCTUnwrap(cases().first { $0.label == "ellipse-smooth" })
        let rotation = simd_quatd(angle:1.03,axis:simd_normalize(SIMD3<Double>(3,2,5)))
        func move(_ point: SIMD3<Double>) -> SIMD3<Double> {
            rotation.act(point * 0.23) + SIMD3(14,-21,30)
        }
        let moved = Oracle(label:sample.label,span:sample.span,offset:sample.offset,
                           simple:false,tube:true,contour:sample.contour.map(move),added:[],quads:[])
        let (base,edges) = try rim(moved)
        let grid = try base.gridFill(edgeIDs:edges,span:moved.span,simple:false).mesh
        XCTAssertTrue(grid.validate().isValid)
        XCTAssertEqual(grid.vertexCount,base.vertexCount+sample.added.count)
        for (result,expected) in zip(grid.vertices.prefix(base.vertexCount),base.vertices) {
            XCTAssertEqual(result.id,expected.id)
            XCTAssertEqual(result.position.x,expected.position.x)
            XCTAssertEqual(result.position.y,expected.position.y)
            XCTAssertEqual(result.position.z,expected.position.z)
        }
        for (vertex,expected) in zip(grid.vertices.dropFirst(base.vertexCount),sample.added) {
            let p = vertex.position
            XCTAssertLessThan(simd_distance(SIMD3(p.x,p.y,p.z),move(expected)),1e-6)
        }
    }

    @MainActor
    func testAttributePreservationAndOneUndoForBothHoles() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let sample = try XCTUnwrap(cases().first { $0.label == "square" })
        var selection = SelectionState(mode:.edit,domain:.edge)
        for _ in 0..<2 {
            let (mesh,edges) = try rim(sample)
            let edited = try mesh.setFaceAttributes(faceIDs:mesh.faces.map(\.id),smooth:true,materialSlot:2).get().mesh
                .setEdgeFlags(edgeIDs:edges,setFlags:UInt32(PG_EDGE_SEAM.rawValue | PG_EDGE_CREASE.rawValue)).get().mesh
                .invertMask().get()
                .uvSetPins(cornerIDs:[mesh.corners[0].id],pinned:true).get().mesh
                .addingUVLayer(name:"Secondary",coordinates:Array(repeating:[0.2,0.7],count:mesh.cornerCount))
                .addingColorLayer(name:"Tint",colors:Array(repeating:[0.1,0.4,0.7,1],count:mesh.cornerCount))
            let obj = SceneObject(name:"Hole",collectionID:scene.rootCollectionID,
                                  kind:.mesh(.init(meshID:edited.meshID)))
            scene.meshes[edited.meshID] = edited
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(obj.id)
            selection.selectedObjectIDs.append(obj.id)
            if selection.activeObjectID == nil { selection.activeObjectID = obj.id }
            var group = MeshComponentSelection()
            group.edges = Set(edges)
            selection.setComponents(group,for:obj.id)
        }
        let history = TransactionHistory(initialSnapshot:scene,initialSelection:selection)
        let result = try MeshEditOperation.gridFill().prepare(label:"Grid Fill",snapshot:scene,selection:selection)
        XCTAssertTrue(history.commit(command:result.command).isCommitted)
        let after = history.committedSnapshot
        XCTAssertEqual(history.currentSelection.domain,.face)
        XCTAssertEqual(history.currentSelection.totalComponentCount,8)
        for (id,original) in scene.meshes {
            let mesh = try XCTUnwrap(after.meshes[id])
            XCTAssertEqual(mesh.edgeCount,original.edgeCount+4)
            XCTAssertTrue(mesh.faces.allSatisfy { $0.materialSlot == 2 && $0.flags == UInt32(PG_FACE_SMOOTH.rawValue) })
            XCTAssertEqual(mesh.edges.prefix(original.edgeCount).map(\.flags),original.edges.map(\.flags))
            XCTAssertEqual(mesh.corners.prefix(original.cornerCount).map(\.flags),original.corners.map(\.flags))
            XCTAssertEqual(mesh.corners.prefix(original.cornerCount).map(\.id),original.corners.map(\.id))
            XCTAssertTrue(mesh.vertices.allSatisfy { $0.mask == 1 })
            XCTAssertEqual(mesh.uvLayers,original.uvLayers)
            XCTAssertEqual(mesh.colorLayers,original.colorLayers)
            for layer in mesh.uvLayers {
                let uv = try XCTUnwrap(original.uvCoordinates(layerID:layer.id)?.first)
                XCTAssertEqual(mesh.uvCoordinates(layerID:layer.id),Array(repeating:uv,count:mesh.cornerCount))
            }
            XCTAssertEqual(mesh.cornerColors(),Array(repeating:[0.1,0.4,0.7,1],count:mesh.cornerCount))
            let roundtrip = try MeshHandle.decodeMPMesh(data:mesh.encodeMPMesh().get()).get().mesh
            XCTAssertEqual(mesh,roundtrip)
        }
        XCTAssertEqual(try history.undo().get(),"Grid Fill")
        XCTAssertEqual(history.committedSnapshot,scene)
        XCTAssertEqual(history.currentSelection,selection)
        XCTAssertEqual(try history.redo().get(),"Grid Fill")
        XCTAssertEqual(history.committedSnapshot,after)
        XCTAssertEqual(history.currentSelection,result.selection)
    }

    private struct Cap: Decodable {
        let added: [SIMD3<Double>]
        let quads: [[Int]]
    }

    func testSingleQuadHasNoPreferredRail() throws {
        let contour: [SIMD3<Double>] = [[0,1,0], [0,0,0], [1,0,0], [1,1,0]]
        let (base, edges) = try rim(contour: contour, depth: 2)
        var uv = Array(repeating: SIMD2<Float>(4, 5), count: base.cornerCount)
        for (i, point) in contour.enumerated() {
            uv[4*i] = [Float(point.x), Float(point.y)]
        }
        let mesh = try base.replacingUVLayer(0, coordinates: uv)
        let cap = try mesh.gridFill(edgeIDs: edges, span: 1, offset: 0, simple: true).mesh
        let filled = try XCTUnwrap(cap.uvCoordinates(layerID: 0))
        XCTAssertEqual(Array(filled.dropFirst(uv.count)), [[0,0],[1,0],[1,1],[0,1]])
    }

    func testNarrowMixedWallsKeepBothEndsOfEachSeam() throws {
        struct Mixed: Decodable {
            let quads: [[Int]]
            let materials: [UInt32]
            let smooth: [Bool]
            let uv: [SIMD2<Float>]
            let tint: [SIMD4<Float>]
        }
        var references: [Mixed]?
        if let path = ProcessInfo.processInfo.environment["MACPOLY_MIXED_REFERENCE"] {
            let rows = try JSONDecoder().decode([Mixed].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            guard rows.count == 2 else { return XCTFail("Expected both mixed-wall strips") }
            references = rows
        }
        // Each opposing pair of long-side walls paints a complete unit
        // square. Short end walls have deliberately incompatible values.
        for (w, offset, side) in [(1, -3, 1.0), (7, 3, -1.0)] {
            let h = 8 - w, n = 2 * (w + h)
            var rimXY = (0..<h).map { SIMD2<Int>(0, h-$0) }
            rimXY += (0..<w).map { SIMD2<Int>($0, 0) }
            rimXY += (0..<h).map { SIMD2<Int>(w, $0) }
            rimXY += (0..<w).map { SIMD2<Int>(w-$0, h) }
            let xy = (0..<n).map { rimXY[($0 + n + offset) % n] }
            let contour = xy.map { p -> SIMD3<Double> in
                let u = Double(p.x) / Double(w), v = Double(p.y) / Double(h)
                return [u + 0.2*v + 0.3*u*v, side*(1.5*v - 0.2*u), 0.2*u*v + 0.15*v]
            }
            let (base, edges) = try rim(contour: contour, depth: 2*side)
            var local = Array(repeating: SIMD2<Float>(4, 5), count: base.cornerCount)
            var continuous = local
            var colors = Array(repeating: SIMD4<Float>(0, 0, 1, 0), count: base.cornerCount)
            for i in 0..<n {
                let a = xy[i], b = xy[(i+1)%n]
                let cell = w == 1 ? min(a.y,b.y) : min(a.x,b.x)
                for (k,p) in [(4*i,a), (4*i+3,b)] {
                    continuous[k] = [Float(p.x)/Float(w), Float(p.y)/Float(h)]
                    if (w == 1 && a.x == b.x) || (h == 1 && a.y == b.y) {
                        let u = Float(p.x - (w == 1 ? 0 : cell)), v = Float(p.y - (w == 1 ? cell : 0))
                        local[k] = [u,v]
                        colors[k] = [u,v,Float(cell)/8,1]
                    }
                }
            }
            let start = (n-offset)%n
            let walls = try base.setFaceAttributes(faceIDs: base.faces.map(\.id), smooth: w != 1, materialSlot: 1).get().mesh
                .setFaceAttributes(faceIDs: [base.faces[start].id], smooth: w == 1, materialSlot: 2).get().mesh
            let original = try walls.replacingUVLayer(0, coordinates: local)
                .uvSetPins(cornerIDs: [walls.corners[4*start+3].id], pinned: true).get().mesh
                .addingUVLayer(name: "Continuous", coordinates: continuous)
                .addingUVLayer(name: "Paint", coordinates: local.map { [1-$0.y,$0.x] }).activatingUVLayer(2)
                .settingRenderUVLayer(0).addingColorLayer(name: "Seams", colors: colors)
            let filled = try original.gridFill(edgeIDs: edges.reversed(), span: UInt32(w), offset: Int32(offset), simple: w == 1).mesh
            XCTAssertEqual(filled.vertexCount, original.vertexCount)
            XCTAssertEqual(filled.faceCount, original.faceCount+7)
            XCTAssertEqual(filled.faces.prefix(n).map(\.materialSlot), original.faces.map(\.materialSlot))
            XCTAssertEqual(filled.faces.prefix(n).map(\.flags), original.faces.map(\.flags))
            let first = original.cornerCount
            let color = try XCTUnwrap(filled.cornerColors())
            XCTAssertEqual(Array(color.prefix(first)), colors)
            var maps = [[SIMD2<Float>]]()
            for id: UInt32 in [0,1,2] {
                let uv = try XCTUnwrap(filled.uvCoordinates(layerID: id))
                XCTAssertEqual(Array(uv.prefix(first)), original.uvCoordinates(layerID: id))
                maps.append(uv)
                let active = try filled.activatingUVLayer(id)
                let pins = active.corners.indices.filter { active.corners[$0].flags & UInt32(PG_CORNER_UV_PINNED.rawValue) != 0 }
                XCTAssertEqual(pins, id == 0 ? [4*start+3] : [])
            }
            for (cell,face) in filled.faces.dropFirst(n).enumerated() {
                XCTAssertEqual(face.materialSlot, 2)
                XCTAssertEqual(face.flags, w == 1 ? UInt32(PG_FACE_SMOOTH.rawValue) : 0)
                let square: [SIMD2<Float>] = [[0,0],[1,0],[1,1],[0,1]]
                for (k,p) in square.enumerated() {
                    let j = Int(face.cornerStart)+k
                    let axis = Float(cell)
                    let whole: SIMD2<Float> = w == 1 ? [p.x,(axis+p.y)/7] : [(axis+p.x)/7,p.y]
                    XCTAssertEqual(maps[0][j], p)
                    XCTAssertEqual(maps[1][j], whole)
                    XCTAssertEqual(maps[2][j], [1-p.y,p.x])
                    XCTAssertEqual(color[j], [p.x,p.y,axis/8,1])
                }
            }
            if let row = references?[w == 1 ? 0 : 1] {
                let cap = filled.faces.dropFirst(n)
                let ids = Dictionary(uniqueKeysWithValues: filled.vertices.prefix(n).enumerated().map {
                    ($1.id, ($0+n+offset)%n)
                })
                let quads = try cap.map { face in
                    try (0..<4).map { try XCTUnwrap(ids[filled.corners[Int(face.cornerStart)+$0].vertexID]) }
                }
                XCTAssertEqual(quads, row.quads)
                XCTAssertEqual(cap.map(\.materialSlot), row.materials)
                guard row.uv.count == 28, row.tint.count == 28, row.smooth.count == 7 else {
                    return XCTFail("Incomplete mixed-wall reference")
                }
                // Blender can choose the competing end wall at a strip corner.
                let ends = w == 1 ? [0,1,26,27] : [0,3,25,26]
                var matching = 0
                for i in 0..<28 {
                    let same = maps[0][first+i] == row.uv[i] && color[first+i] == row.tint[i]
                    if same { matching += 1 }
                    if !ends.contains(i) { XCTAssertTrue(same, "Rail corner \(i)") }
                }
                let smooth = cap.map { $0.flags & UInt32(PG_FACE_SMOOTH.rawValue) != 0 }
                let shading = zip(smooth, row.smooth).filter { $0 == $1 }.count
                print("Mixed \(w) × \(h) matches \(matching)/28 UV and color samples, \(shading)/7 shading flags")
            }
            XCTAssertEqual(try MeshHandle.decodeMPMesh(data: filled.encodeMPMesh().get()).get().mesh, filled)
        }
    }

    // The four straight rails bound a twisted bilinear surface. Predict every
    // corner from grid coordinates, without using Blender or mesh remaps.
    func testTaperedDuctsIncludingSingleRowAndColumn() throws {
        var reference: [Cap]?
        if let path = ProcessInfo.processInfo.environment["MACPOLY_TAPERED_REFERENCE"] {
            let rows = try JSONDecoder().decode([Cap].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            guard rows.count == 3 else { return XCTFail("Expected three tapered duct openings") }
            reference = rows
        }
        // The last span exceeds Blender's hard limit. Check it analytically.
        for (index, (w, h)) in [(1, 1499), (999, 1), (5, 251), (1499, 1)].enumerated() {
            func point(_ x: Int, _ y: Int) -> SIMD3<Double> {
                let u = Double(x) / Double(w), v = Double(y) / Double(h)
                return [u + 0.2*v + 0.3*u*v, 1.5*v - 0.2*u, 0.2*u*v + 0.15*v]
            }
            var contour = (0..<h).map { point(0, h-$0) }
            contour += (0..<w).map { point($0, 0) }
            contour += (0..<h).map { point(w, $0) }
            contour += (0..<w).map { point(w-$0, h) }
            let (mesh, edges) = try rim(contour: contour, depth: 2)
            let original = try mesh.encodeMPMesh().get()
            XCTAssertThrowsError(try mesh.gridFill(edgeIDs: edges, span: UInt32(w+h)))
            XCTAssertEqual(try mesh.encodeMPMesh().get(), original)
            let filled = try mesh.gridFill(edgeIDs: edges.reversed(), span: UInt32(w), simple: false).mesh
            XCTAssertTrue(filled.validate().isValid)
            XCTAssertEqual(filled.vertexCount - mesh.vertexCount, (w-1)*(h-1))
            XCTAssertEqual(filled.edgeCount - mesh.edgeCount, (w-1)*h + (h-1)*w)
            XCTAssertEqual(filled.faceCount - mesh.faceCount, w*h)
            let vertices = filled.vertices
            let positions = vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
            let indices = Dictionary(uniqueKeysWithValues: vertices.enumerated().map { ($1.id, $0) })
            let corners = filled.corners
            var quads = [[Int]](), deviation = 0.0
            for (i, face) in filled.faces.dropFirst(mesh.faceCount).enumerated() {
                guard face.cornerCount == 4 else { return XCTFail("Expected four corners") }
                let x = i % w, y = i / w
                let expected = [point(x, y), point(x+1, y), point(x+1, y+1), point(x, y+1)]
                let quad = try (0..<4).map { try XCTUnwrap(indices[corners[Int(face.cornerStart) + $0].vertexID]) }
                quads.append(quad)
                for k in 0..<4 {
                    deviation = max(deviation, simd_distance(expected[k], positions[quad[k]]))
                }
            }
            XCTAssertLessThan(deviation, 1e-12, "Tapered \(w) × \(h)")
            if let reference, index < reference.count {
                let cap = reference[index]
                XCTAssertEqual(quads, cap.quads)
                let added = positions.dropFirst(mesh.vertexCount)
                XCTAssertEqual(added.count, cap.added.count)
                let error = zip(added, cap.added).map { simd_distance($0, $1) }.max() ?? 0
                print("Tapered \(w) × \(h), maximum vertex deviation \(deviation), Blender difference \(error)")
                XCTAssertLessThan(error, 1e-6)
            }
        }
    }

    /// Two duct ends in opposite directions. Their contours are asymmetric
    /// in plan and vary in height. See Scripts/Parity/production_model_grid.py.
    private func duct(_ n: Int, side: Double) throws -> (MeshHandle, Set<UInt64>) {
        var contour: [SIMD3<Double>] = []
        for i in 0..<n {
            let a = Double(i) * 2 * Double.pi / Double(n)
            let x = 1.3 * cos(a) + 0.08 * cos(2 * a)
            let y = side * (0.87 * sin(a) + 0.04 * sin(3 * a))
            let z = 0.16 * sin(2 * a) + 0.045 * cos(3 * a)
            contour.append([x, y, z])
        }
        let (base, edges) = try rim(contour: contour, depth: 2 * side)
        // Offset -3 starts the perimeter at vertex index 3. Walk a unit
        // rectangle starting at its lower left, independent of the 3D rim.
        let rows = n / 2 - 10
        var perimeter = [SIMD2<Float>]()
        for i in 0..<rows { perimeter.append([0, 1 - Float(i) / Float(rows)]) }
        for i in 0..<10 { perimeter.append([Float(i) / 10, 0]) }
        for i in 0..<rows { perimeter.append([1, Float(i) / Float(rows)]) }
        for i in 0..<10 { perimeter.append([1 - Float(i) / 10, 1]) }
        let uv = Array(perimeter.suffix(3)) + perimeter.dropLast(3)
        // At each wall seam the two samples disagree. Only the outgoing
        // corner supplies the patch, never its neighbor or their average.
        let samples = uv.flatMap { [$0, SIMD2<Float>(2, 3), [4, 5], [6, 7]] }
        let bake = samples.map { SIMD2<Float>(1 - $0.y, $0.x) }
        var colors = Array(repeating: SIMD4<Float>(1, 0, 0, 0), count: base.cornerCount)
        for (i, p) in uv.enumerated() { colors[4 * i] = [p.x, p.y, p.x * p.y, 1 - p.x * p.y] }
        let seam = Array(edges.sorted().prefix(2))
        let marked = try base.setEdgeFlags(edgeIDs: seam, setFlags: UInt32(PG_EDGE_SEAM.rawValue)).get().mesh
            .settingCreases(edgeIDs: seam, weights: [0.25, 0.75])
            .settingBevelWeights(edgeIDs: seam, weights: [0.5, 0.875])
            .setFaceAttributes(faceIDs: [base.faces[3].id], smooth: true, materialSlot: 2).get().mesh
        let mapped = try marked.replacingUVLayer(0, coordinates: samples)
            .uvSetPins(cornerIDs: [base.corners[12].id], pinned: true).get().mesh
            .addingUVLayer(name: "Bake", coordinates: bake).activatingUVLayer(1)
            .uvSetPins(cornerIDs: [base.corners[16].id], pinned: true).get().mesh
            .settingRenderUVLayer(0).addingColorLayer(name: "Tint", colors: colors)
        let masks = uv.map { $0.x * $0.y } + Array(repeating: Float(0.5), count: n)
        return (try XCTUnwrap(mapped.withMask(masks)), Set(edges))
    }

    private func checkDuctAttributes(_ mesh: MeshHandle, original: MeshHandle, rows: Int) throws {
        XCTAssertEqual(mesh.uvLayers, original.uvLayers)
        XCTAssertEqual(mesh.colorLayers, original.colorLayers)
        XCTAssertEqual(mesh.activeUVLayerID, 1)
        XCTAssertEqual(mesh.renderUVLayerID, 0)
        XCTAssertEqual(mesh.vertices.prefix(original.vertexCount).map(\.mask), original.vertices.map(\.mask))
        XCTAssertEqual(mesh.edges.prefix(original.edgeCount).map(\.id), original.edges.map(\.id))
        XCTAssertEqual(mesh.edges.prefix(original.edgeCount).map(\.flags), original.edges.map(\.flags))
        XCTAssertTrue(mesh.edges.dropFirst(original.edgeCount).allSatisfy { $0.flags == 0 })
        let seams = mesh.edges.filter { $0.flags & UInt32(PG_EDGE_SEAM.rawValue) != 0 }.sorted { $0.id < $1.id }
        XCTAssertEqual(seams.map { pg_edge_crease_weight($0.flags) }, [0.25, 0.75])
        XCTAssertEqual(seams.map { pg_edge_bevel_weight($0.flags) }, [0.5, 0.875])
        for (i, face) in original.faces.enumerated() {
            XCTAssertEqual(mesh.faces[i].materialSlot, face.materialSlot)
            XCTAssertEqual(mesh.faces[i].flags, face.flags)
        }
        let count = original.cornerCount
        XCTAssertEqual(mesh.corners.prefix(count).map(\.id), original.corners.map(\.id))
        XCTAssertEqual(mesh.corners.prefix(count).map(\.flags), original.corners.map(\.flags))
        for (layer, pin) in [(UInt32(0), 12), (1, 16)] {
            let active = try mesh.activatingUVLayer(layer)
            let pins = active.corners.indices.filter { active.corners[$0].flags & UInt32(PG_CORNER_UV_PINNED.rawValue) != 0 }
            XCTAssertEqual(pins, [pin])
            XCTAssertEqual(Array(try XCTUnwrap(mesh.uvCoordinates(layerID: layer)).prefix(count)),
                           original.uvCoordinates(layerID: layer))
        }
        let colors = try XCTUnwrap(mesh.cornerColors())
        XCTAssertEqual(Array(colors.prefix(count)), original.cornerColors())
        let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: 0))
        let bake = try XCTUnwrap(mesh.uvCoordinates(layerID: 1))
        let masks = Dictionary(uniqueKeysWithValues: mesh.vertices.map { ($0.id, $0.mask) })
        // Both opposite rail interpolants reproduce bilinear data, so no
        // implementation weights or smooth 3D positions enter the oracle.
        let offsets = [(0, 0), (1, 0), (1, 1), (0, 1)]
        for (i, face) in mesh.faces.dropFirst(original.faceCount).enumerated() {
            XCTAssertEqual(face.materialSlot, 2)
            XCTAssertEqual(face.flags, UInt32(PG_FACE_SMOOTH.rawValue))
            for (k, offset) in offsets.enumerated() {
                let u = Float(i % 10 + offset.0) / 10
                let v = Float(i / 10 + offset.1) / Float(rows)
                let j = Int(face.cornerStart) + k
                XCTAssertLessThan(simd_distance(uv[j], [u, v]), 1e-6)
                XCTAssertLessThan(simd_distance(bake[j], [1 - v, u]), 1e-6)
                XCTAssertLessThan(simd_distance(colors[j], [u, v, u * v, 1 - u * v]), 1e-6)
                XCTAssertEqual(try XCTUnwrap(masks[mesh.corners[j].vertexID]), u * v, accuracy: 1e-6)
            }
        }
    }

    private func checkCap(_ mesh: MeshHandle, original: MeshHandle, selection: MeshComponentSelection,
                          n: Int, side: Double, reference: Cap?) throws {
        let rows = n / 2 - 10
        XCTAssertEqual(mesh.faceCount - original.faceCount, 10 * rows)
        guard mesh.vertexCount - original.vertexCount == 9 * (rows - 1) else {
            return XCTFail("Unexpected number of new vertices on the \(n)-edge opening")
        }
        XCTAssertEqual(mesh.edgeCount - original.edgeCount, (4 * 10 * rows - n) / 2)
        let cap = mesh.faces.dropFirst(original.faceCount)
        XCTAssertEqual(selection.faces, Set(cap.map(\.id)))
        let positions = mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        for (i, vertex) in original.vertices.enumerated() {
            XCTAssertEqual(mesh.vertices[i].id, vertex.id)
            XCTAssertEqual(positions[i], SIMD3(vertex.position.x, vertex.position.y, vertex.position.z))
        }
        // Reconstruct directed edges from corners, independently of the mesh
        // validator and the remap. Every seam must oppose the adjacent wall.
        let indices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        var quads = [[Int]](), directions = Set<SIMD2<Int>>()
        for face in cap {
            let quad = try (0..<face.cornerCount).map { corner in
                try XCTUnwrap(indices[mesh.corners[Int(face.cornerStart + corner)].vertexID])
            }
            guard quad.count == 4, Set(quad).count == 4 else { return XCTFail("Expected a quad with four distinct corners") }
            quads.append(quad)
            var twiceArea = 0.0
            for i in 0..<4 {
                let a = quad[i], b = quad[(i + 1) % 4]
                XCTAssertTrue(directions.insert([a, b]).inserted, "Duplicate directed edge \(a) → \(b)")
                twiceArea += simd_cross(positions[a], positions[b]).z
            }
            XCTAssertGreaterThan(side * twiceArea, 0)
        }
        for i in 0..<n {
            let j = (i + 1) % n
            XCTAssertNotNil(directions.remove([i, j]))
            XCTAssertFalse(directions.contains([j, i]))
        }
        for edge in directions { XCTAssertTrue(directions.contains([edge.y, edge.x])) }
        try checkDuctAttributes(mesh, original: original, rows: rows)
        let decoded = try MeshHandle.decodeMPMesh(data: mesh.encodeMPMesh().get()).get().mesh
        try checkDuctAttributes(decoded, original: original, rows: rows)
        if let reference {
            XCTAssertEqual(quads, reference.quads)
            let added = positions.dropFirst(original.vertexCount)
            XCTAssertEqual(added.count, reference.added.count)
            let error = try XCTUnwrap(zip(added, reference.added).map { simd_distance($0, $1) }.max())
            print("Duct \(n), maximum vertex deviation \(error)")
            XCTAssertLessThan(error, 1e-6)
        }
    }

    @MainActor
    func testPairedDuctsFillTogetherOrStayUnchanged() throws {
        var reference: [Cap]?
        if let path = ProcessInfo.processInfo.environment["MACPOLY_DUCT_REFERENCE"] {
            let rows = try JSONDecoder().decode([Cap].self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            guard rows.count == 2 else { return XCTFail("Expected both duct openings") }
            reference = rows
        }
        let openings: [(Int, Double)] = [(40, 1), (56, -1)]
        var scene = DocumentSnapshot.makeEmpty()
        var selection = SelectionState(mode: .edit, domain: .edge)
        var originals = [MeshID: Data]()
        for (n, side) in openings {
            let (mesh, edges) = try duct(n, side: side)
            XCTAssertEqual(edges.count, n)
            let obj = SceneObject(name: "Duct \(n)", collectionID: scene.rootCollectionID,
                                  transform: Transform(translation: [2 * side, 0, 0]), kind: .mesh(.init(meshID: mesh.meshID)))
            originals[mesh.meshID] = try mesh.encodeMPMesh().get()
            scene.meshes[mesh.meshID] = mesh
            scene.objects[obj.id] = obj
            scene.objectOrder.append(obj.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(obj.id)
            selection.selectedObjectIDs.append(obj.id)
            if selection.activeObjectID == nil { selection.activeObjectID = obj.id }
            var parts = MeshComponentSelection()
            parts.edges = edges
            selection.setComponents(parts, for: obj.id)
        }
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        let operation = MeshEditOperation.gridFill(span: 10, offset: -3, simple: false)
        let result = try operation.prepare(label: "Fill ducts", snapshot: scene, selection: selection)
        XCTAssertTrue(history.commit(command: result.command).isCommitted)
        let filled = history.committedSnapshot
        let filledBytes = try filled.meshes.mapValues { try $0.encodeMPMesh().get() }
        XCTAssertEqual(history.currentSelection.domain, .face)
        XCTAssertEqual(history.currentSelection.totalComponentCount, 280)
        for (i, id) in scene.objectOrder.enumerated() {
            let key = try XCTUnwrap(scene.objects[id]?.kind.meshData?.meshID)
            try checkCap(XCTUnwrap(filled.meshes[key]), original: XCTUnwrap(scene.meshes[key]),
                         selection: history.currentSelection.components(for: id),
                         n: openings[i].0, side: openings[i].1, reference: reference?[i])
        }
        XCTAssertEqual(try history.undo().get(), "Fill ducts")
        XCTAssertEqual(history.currentSelection, selection)
        XCTAssertEqual(history.committedSnapshot, scene)

        // Leave 54 edges on the second rim. This passes the even-count and
        // span checks but the missing pair leaves an open chain.
        let last = try XCTUnwrap(scene.objectOrder.last)
        let key = try XCTUnwrap(scene.objects[last]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(scene.meshes[key])
        var broken = selection
        var parts = selection.components(for: last)
        let gap = mesh.vertices[1].id
        parts.edges.subtract(mesh.edges.filter { $0.v0 == gap || $0.v1 == gap }.map(\.id))
        XCTAssertEqual(parts.edges.count, 54)
        broken.setComponents(parts, for: last)
        history.updateSelection(broken)
        try history.beginPreview(label: "Fill ducts").get()
        XCTAssertThrowsError(try operation.preview(in: history)) { error in
            guard case PolyCoreError.geometryFailure(.topologyInvariant, _, _) = error else {
                return XCTFail("Expected an open rim refusal, got \(error)")
            }
        }
        XCTAssertFalse(history.commitPreview().isCommitted)
        XCTAssertEqual(history.committedSnapshot, scene)
        XCTAssertEqual(history.currentSelection, broken)
        XCTAssertEqual(history.undoCount, 0)
        XCTAssertEqual(history.redoCount, 1)
        for (id, bytes) in originals {
            XCTAssertEqual(try XCTUnwrap(history.committedSnapshot.meshes[id]).encodeMPMesh().get(), bytes)
        }
        XCTAssertEqual(try history.redo().get(), "Fill ducts")
        XCTAssertEqual(history.committedSnapshot, filled)
        XCTAssertEqual(try history.committedSnapshot.meshes.mapValues { try $0.encodeMPMesh().get() }, filledBytes)
        XCTAssertEqual(history.currentSelection, result.selection)
    }

    func testFoldedSmoothGridLeavesTheRimAvailableForSimpleFill() throws {
        var contour = try XCTUnwrap(cases().first { $0.label == "sixteen-smooth" }).contour
        contour[2] *= 0.8
        contour[2].z = 0.1
        let row = Oracle(label:"dent",span:6,offset:0,simple:false,tube:true,
                         contour:contour,added:[],quads:[])
        let (mesh,edges) = try rim(row)
        let original = try mesh.encodeMPMesh().get()
        XCTAssertThrowsError(try mesh.gridFill(edgeIDs:edges,span:row.span,simple:false))
        XCTAssertEqual(try mesh.encodeMPMesh().get(),original)
        let simple = try mesh.gridFill(edgeIDs:edges,span:row.span,simple:true)
        XCTAssertTrue(simple.mesh.validate().isValid)
        XCTAssertEqual(simple.mesh.faceCount,mesh.faceCount+12)
    }

    func testAutomaticCornersAndOffsetExtremes() throws {
        let row = try XCTUnwrap(cases().first { $0.label == "aligned_rectangle" })
        let (rectangle,edges) = try rim(row)
        let automatic = try rectangle.gridFill(edgeIDs:edges)
        XCTAssertEqual(automatic.mesh,try rectangle.gridFill(edgeIDs:edges,span:row.span).mesh)
        let (tube,rimEdges) = try rim(XCTUnwrap(cases().first { $0.label == "tube" }))
        for offset in [Int32.min,Int32.max] {
            let reduced = offset % Int32(rimEdges.count)
            XCTAssertEqual(try tube.gridFill(edgeIDs:rimEdges,offset:offset).mesh,
                           try tube.gridFill(edgeIDs:rimEdges,offset:reduced).mesh)
        }
    }

    func testRejectsInvalidEdgesAndOversizedRequests() throws {
        let (base,edges) = try rim(XCTUnwrap(cases().first { $0.label == "tube" }))
        let before = try base.encodeMPMesh().get()
        XCTAssertThrowsError(try base.gridFill(edgeIDs:Array(edges.dropFirst())))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:Array(edges.dropFirst(2))))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:edges,span:4))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:edges+Array(edges.prefix(2))))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:[1,2,3,4]))
        XCTAssertThrowsError(try base.gridFill(edgeIDs:edges,broker:ResourceBroker(limits:.init(cpuScratchBytes:1))))
        XCTAssertEqual(try base.encodeMPMesh().get(),before)
    }
}
