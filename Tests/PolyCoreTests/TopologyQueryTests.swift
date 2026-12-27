import XCTest
import PolyCore

/// Independent indices from Scripts/Parity/topology_selection.py on Blender 5.3.0 and 5.3.1.
final class TopologyQueryTests: XCTestCase {
    private func study() throws -> MeshHandle {
        try MeshHandle.buildFromRaw(
            positions: [[0,0,0],[1,0,0],[1,1,0],[0,1,0],[0,0,1],[1,0,1],[2,0,0],[3,0,0],[2,1,0],[4,4,0]],
            faceCornerCounts: [4,4,3], faceVertexIndices: [0,1,2,3,1,0,4,5,6,7,8]).get().mesh
    }

    private func edgePairs(_ mesh: MeshHandle, _ query: MeshTopologyQuery) throws -> [[Int]] {
        let selected = Set(try mesh.selectTopology(query))
        let lookup = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($0.element.id, $0.offset) })
        return mesh.edges.filter { selected.contains($0.id) }.map {
            [lookup[$0.v0]!,lookup[$0.v1]!].sorted()
        }.sorted { $0.lexicographicallyPrecedes($1) }
    }

    func testNonManifoldBoundaryAndClosedFan() throws {
        let mesh = try study()
        XCTAssertEqual(try edgePairs(mesh,.nonManifold(.edge)),[[0,3],[0,4],[1,2],[1,5],[2,3],[4,5],[6,7],[6,8],[7,8]])
        XCTAssertEqual(try mesh.selectTopology(.nonManifold(.vertex)),mesh.vertices.map(\.id).sorted())
        XCTAssertThrowsError(try mesh.selectTopology(.nonManifold(.face)))
        let cube = MeshHandle.cube(size:[1,1,1])
        XCTAssertEqual(try cube.selectTopology(.nonManifold(.vertex)),[])
        XCTAssertEqual(try cube.selectTopology(.nonManifold(.edge)),[])
    }

    func testTwoClosedShellsSharingOnlyAVertexRemainInspectable() throws {
        let mesh = try MeshHandle.buildFromRaw(
            positions:[[0,0,0],[1,0,0],[0,1,0],[0,0,1],[-1,0,0],[0,-1,0],[0,0,-1]],
            faceCornerCounts:Array(repeating:3,count:8),
            faceVertexIndices:[0,1,2, 0,2,3, 0,3,1, 1,3,2, 0,4,5, 0,5,6, 0,6,4, 4,6,5],
            allowReadOnlyFallback:true).get().mesh
        XCTAssertTrue(mesh.isReadOnlyPreview)
        XCTAssertEqual(try mesh.selectTopology(.nonManifold(.edge)),[])
        XCTAssertEqual(try mesh.selectTopology(.nonManifold(.vertex)),[mesh.vertices[0].id])
    }

    func testLooseInAllDomains() throws {
        let mesh = try study()
        XCTAssertEqual(mesh.vertexCount,10)
        XCTAssertEqual(try mesh.selectTopology(.loose(.vertex)),[try XCTUnwrap(mesh.vertices.last?.id)])
        XCTAssertEqual(try mesh.selectTopology(.loose(.face)),[mesh.faces[2].id])
        XCTAssertEqual(try mesh.selectTopology(.loose(.edge)),[])
    }

    func testFaceSidesComparisons() throws {
        let mesh = try study()
        XCTAssertEqual(try mesh.selectTopology(.faceSides(.equal,4)),mesh.faces.prefix(2).map(\.id).sorted())
        XCTAssertEqual(try mesh.selectTopology(.faceSides(.notEqual,4)),[mesh.faces[2].id])
        XCTAssertEqual(try mesh.selectTopology(.faceSides(.less,4)),[mesh.faces[2].id])
        XCTAssertEqual(try mesh.selectTopology(.faceSides(.greater,4)),[])
        XCTAssertThrowsError(try mesh.selectTopology(.faceSides(.equal,2)))
    }

    func testSharpEdgesStrictDihedral() throws {
        let mesh = try study()
        for degrees in [0.0,30,89,90,91,180] {
            XCTAssertEqual(try edgePairs(mesh,.sharpEdges(radians:degrees * .pi / 180)),degrees < 90 ? [[0,1]] : [])
        }
        for invalid in [Double.nan, -Double.infinity, -1, 4] {
            XCTAssertThrowsError(try mesh.selectTopology(.sharpEdges(radians:invalid)))
        }
    }

    func testMultiCageReplacementExtensionAndAtomicFailure() throws {
        var scene = DocumentSnapshot.makeEmpty()
        for mesh in [try study(),MeshHandle.cube(size:[1,1,1])] {
            let item = SceneObject(name:"Sheet",collectionID:scene.rootCollectionID,kind:.mesh(.init(meshID:mesh.meshID)))
            scene.meshes[mesh.meshID] = mesh
            scene.objects[item.id] = item
            scene.objectOrder.append(item.id)
        }
        var s = SelectionState(mode:.edit,domain:.vertex,selectedObjectIDs:scene.objectOrder,
                               activeObjectID:scene.objectOrder.first,selectedVertexIDs:[123])
        try s.selectTopology(.faceSides(.equal,4),in:scene)
        XCTAssertTrue(s.selectedVertexIDs.isEmpty)
        XCTAssertEqual(s.totalComponentCount,8)
        try s.selectTopology(.loose(.face),in:scene,extend:true)
        XCTAssertEqual(s.totalComponentCount,9)
        let original = s
        scene.objects.removeValue(forKey:scene.objectOrder[1])
        XCTAssertThrowsError(try s.selectTopology(.nonManifold(.edge),in:scene))
        XCTAssertEqual(s,original)
    }
}

final class AxisSelectionTests: XCTestCase {
    private struct Case: Decodable {
        let axis: Int
        let domain: ComponentDomain
        let seeds, selected: [[Int]]
        let action: String
        let extend: Bool?
        let sign: String?
        let threshold: Double?
    }

    private func sheet(_ axis: Int) throws -> MeshHandle {
        var points = [SIMD3<Double>]()
        var loops = [UInt32]()
        for i in 0..<15 {
            var p = SIMD3<Double>.zero
            p[axis] = Double(i % 5 - 2)
            p[(axis + 1) % 3] = Double(i / 5 - 1)
            points.append(p)
            if i < 10 && i % 5 < 4 {
                let j = UInt32(i)
                loops += [j, j+1, j+6, j+5]
            }
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: 8),
                                           faceVertexIndices: loops).get().mesh
    }

    private func scene(_ meshes: [MeshHandle]) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        for mesh in meshes {
            var item = SceneObject(name: "Offset", collectionID: doc.rootCollectionID,
                                   kind: .mesh(.init(meshID: mesh.meshID)))
            item.transform = Transform(translation: [10, 11, 12])
            doc.meshes[mesh.meshID] = mesh
            doc.objects[item.id] = item
            doc.objectOrder.append(item.id)
        }
        return doc
    }

    func testAxisOperatorsAgainstBlender() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Fixtures/Parity/axis-selection.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertEqual(cases.count, 54)
        for (index, row) in cases.enumerated() {
            let mesh = try sheet(row.axis), doc = scene([mesh])
            let object = doc.objectOrder[0]
            var ids = [[Int]: UInt64]()
            switch row.domain {
            case .vertex: for (i, vertex) in mesh.vertices.enumerated() { ids[[i]] = vertex.id }
            case .face: for (i, face) in mesh.faces.enumerated() { ids[[i]] = face.id }
            case .edge:
                let offsets = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
                for edge in mesh.edges {
                    let pair = [try XCTUnwrap(offsets[edge.v0]), try XCTUnwrap(offsets[edge.v1])]
                    ids[pair.sorted()] = edge.id
                }
            }
            var s = SelectionState(mode: .edit, domain: row.domain, selectedObjectIDs: [object], activeObjectID: object)
            var g = MeshComponentSelection()
            let seeds = try row.seeds.map { try XCTUnwrap(ids[$0]) }
            g[row.domain] = Set(seeds)
            g.active = seeds.last
            s.setComponents(g, for: object)
            if row.action == "mirror" {
                try s.selectMirror(in: doc, axis: row.axis, extend: XCTUnwrap(row.extend))
            } else {
                let side = try XCTUnwrap(VertexSide(rawValue: row.sign ?? ""))
                try s.selectSideOfActive(in: doc, axis: row.axis, side: side, threshold: XCTUnwrap(row.threshold))
                XCTAssertEqual(s.activeElementID, seeds.last)
            }
            let expected = Set(try row.selected.map { try XCTUnwrap(ids[$0]) })
            XCTAssertEqual(s.components(for: object)[row.domain], expected, "Blender case \(index)")
        }
    }

    func testAxisSelectionSkipsHiddenPartsAndRejectsStaleSeeds() throws {
        let base = try sheet(0)
        let right = Set([base.faces[3].id, base.faces[7].id])
        let mesh = try base.hidingParts(right, in: .face)
        let doc = scene([mesh]), seed = mesh.vertices[0].id
        var s = SelectionState(mode: .edit, domain: .vertex, selectedObjectIDs: doc.objectOrder,
                               activeObjectID: doc.objectOrder.first, selectedVertexIDs: [seed], activeElementID: seed)
        let original = s
        let tiny = ResourceBroker(limits: .init(cpuScratchBytes: 1))
        XCTAssertThrowsError(try s.selectMirror(in: doc, axis: 0, extend: false, broker: tiny))
        XCTAssertEqual(s, original)
        try s.selectMirror(in: doc, axis: 0, extend: true)
        XCTAssertEqual(s, original)
        try s.selectSideOfActive(in: doc, axis: 0, side: .positive)
        XCTAssertEqual(s.selectedVertexIDs.count, 12)
        s.selectedVertexIDs.insert(mesh.vertices[4].id)
        let stale = s
        XCTAssertThrowsError(try s.selectMirror(in: doc, axis: 0, extend: false))
        XCTAssertThrowsError(try s.selectSideOfActive(in: doc, axis: 0, side: .positive))
        XCTAssertEqual(s, stale)
    }

    func testSideOfActiveAtomicityAndSelectionHistory() throws {
        let a = try sheet(0), b = try sheet(1)
        var doc = scene([a, b])
        let other = doc.objectOrder[1]
        var s = SelectionState(mode: .edit, domain: .vertex, selectedObjectIDs: doc.objectOrder,
                               activeObjectID: doc.objectOrder[0], selectedVertexIDs: [a.vertices[7].id],
                               activeElementID: a.vertices[7].id)
        var g = MeshComponentSelection()
        g.vertices = [b.vertices[7].id]
        g.active = b.vertices[7].id
        s.setComponents(g, for: other)
        let initial = s
        doc.objects[other]?.locked = true
        XCTAssertThrowsError(try s.selectSideOfActive(in: doc, axis: 0, side: .aligned))
        doc.objects[other]?.locked = false
        for invalid in [0, -1, .nan, .infinity, 51] as [Double] {
            XCTAssertThrowsError(try s.selectSideOfActive(in: doc, axis: 0, side: .aligned, threshold: invalid))
        }
        let tiny = ResourceBroker(limits: .init(cpuScratchBytes: 1))
        XCTAssertThrowsError(try s.selectSideOfActive(in: doc, axis: 0, side: .aligned, broker: tiny))
        XCTAssertEqual(s, initial)
        try s.selectSideOfActive(in: doc, axis: 0, side: .aligned)
        XCTAssertEqual(s.selectedVertexIDs.count, 3)
        XCTAssertEqual(s.components(for: other).vertices.count, 15)
        let history = TransactionHistory(initialSnapshot: doc, initialSelection: initial)
        history.updateSelection(s)
        XCTAssertFalse(history.isDirty)
        XCTAssertFalse(history.canUndo)
        XCTAssertEqual(history.currentSelection, s)
    }
}

extension TopologyQueryTests {
    func testShrinkLooseVerticesAcrossDenseThreshold() throws {
        let points = (0..<65).map { SIMD3<Double>(Double($0), 0, 0) } + [[0,1,0], [1,1,0], [0,2,0]]
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [3],
                                               faceVertexIndices: [65,66,67]).get().mesh
        for count in [1, 63, 64, 65] {
            let ids = mesh.vertices.prefix(count).map(\.id)
            XCTAssertEqual(try mesh.selectShrink(domain: .vertex, ids: ids).get(), ids.sorted())
        }
        let repeated = Array(repeating: mesh.vertices[0].id, count: 64)
        XCTAssertEqual(try mesh.selectShrink(domain: .vertex, ids: repeated).get(), [mesh.vertices[0].id])
    }

    func testShrinkPreservesOnlyCompleteCornerLoopsAndInteriorFans() throws {
        let mesh = MeshHandle.plane(segX: 2, segZ: 2)
        let corners = mesh.corners.map(\.id)
        let shrunk = try mesh.selectShrink(domain: .corner, ids: Array(corners.dropLast())).get()
        XCTAssertEqual(shrunk, corners.dropLast(4).sorted())
        let faces = mesh.faces.map(\.id)
        XCTAssertEqual(try mesh.selectShrink(domain: .face, ids: faces).get(), faces.sorted())
        XCTAssertTrue(try mesh.selectShrink(domain: .face, ids: Array(faces.dropLast())).get().isEmpty)
        let edges = mesh.edges.map(\.id)
        XCTAssertEqual(try mesh.selectShrink(domain: .edge, ids: edges).get(), edges.sorted())
        let missing = mesh.edges[0]
        let expected = mesh.edges.filter { e in
            ![e.v0, e.v1].contains { $0 == missing.v0 || $0 == missing.v1 }
        }.map(\.id)
        XCTAssertEqual(try mesh.selectShrink(domain: .edge, ids: Array(edges.dropFirst())).get(), expected.sorted())
    }

    func testCheckerCannotBridgeHiddenQuad() throws {
        let strip = try MeshHandle.buildFromRaw(positions: (0..<8).map { [Double($0 % 4), Double($0 / 4), 0] },
            faceCornerCounts: [4,4,4], faceVertexIndices: [0,1,5,4, 1,2,6,5, 2,3,7,6]).get().mesh
        let mesh = try strip.hidingParts([strip.faces[1].id], in: .face)
        let v = mesh.vertices.map(\.id)
        let ring = try (0..<4).map { i in
            try XCTUnwrap(mesh.edges.first { Set([$0.v0, $0.v1]) == Set([v[i], v[i + 4]]) }).id
        }
        XCTAssertEqual(try mesh.checkerDeselect(in: .edge, selected: Set(ring), active: ring[0]), Set(ring.dropFirst()))
        XCTAssertEqual(try mesh.checkerDeselect(in: .vertex, selected: Set(v), active: v[0]),
                       Set([v[1],v[4],v[2],v[3],v[6],v[7]]))
    }
}
